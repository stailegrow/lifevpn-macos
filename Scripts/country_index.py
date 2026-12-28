#!/usr/bin/env python3
"""Country range index reference generator/reader; no network, no subscriptions."""
import argparse
import bisect
import csv
import gzip
import hashlib
import io
import ipaddress
import pathlib
import struct
import time

MAGIC = b'LFCI'
VERSION = 1
HEADER = struct.Struct('>4sIII32s')
ROW_SIZES = {4:10,6:34}
ISO = frozenset('AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG UM US UY UZ VA VC VE VG VI VN VU WF WS YE YT ZA ZM ZW'.split())
MAX_ROWS = 2_000_000
SPECIAL4 = tuple(map(ipaddress.ip_network,['0.0.0.0/8','10.0.0.0/8','100.64.0.0/10','127.0.0.0/8','169.254.0.0/16','172.16.0.0/12','192.0.0.0/24','192.0.2.0/24','192.88.99.0/24','192.168.0.0/16','198.18.0.0/15','198.51.100.0/24','203.0.113.0/24','224.0.0.0/4','240.0.0.0/4']))
SPECIAL6 = tuple(map(ipaddress.ip_network,['2001::/23','2001:db8::/32','2002::/16','3fff::/20']))
GLOBAL6 = ipaddress.ip_network('2000::/3')


def build(raw, expected_sha1):
    if hashlib.sha1(raw).hexdigest() != expected_sha1:
        raise ValueError('raw source digest mismatch')
    ranges = {4:[],6:[]}
    previous_end = {4:-1,6:-1}
    for row in csv.reader(io.StringIO(raw.decode('ascii'),newline='')):
        if len(row) != 3: raise ValueError('invalid CSV field count')
        x,y,c = row
        a,b = ipaddress.ip_address(x),ipaddress.ip_address(y)
        if a.version != b.version or int(a)>int(b) or int(a)<=previous_end[a.version]:
            raise ValueError('overlap, order or invalid range')
        v,lo,hi = a.version,int(a),int(b)
        previous_end[v] = hi
        if c in {'ZZ','XK'}: continue  # unknown or non-ISO code; neutral
        if c not in ISO: raise ValueError('unknown ISO country')
        out = ranges[v]
        if out and out[-1][1]+1==lo and out[-1][2]==c:
            out[-1]=(out[-1][0],hi,c)
        else: out.append((lo,hi,c))
    if sum(map(len,ranges.values()))>MAX_ROWS: raise ValueError('too many ranges')
    b=bytearray(HEADER.pack(MAGIC,VERSION,len(ranges[4]),len(ranges[6]),hashlib.sha256(raw).digest()))
    for v,n in [(4,4),(6,16)]:
        for lo,hi,c in ranges[v]:
            b.extend(lo.to_bytes(n,'big')); b.extend(hi.to_bytes(n,'big')); b.extend(c.encode('ascii'))
    return bytes(b), {v:len(ranges[v]) for v in ranges}


class CountryIndex:
    def __init__(self,data,expected_digest=None):
        self.data=memoryview(data)
        if len(data)<HEADER.size: raise ValueError('truncated header')
        magic,version,n4,n6,source=HEADER.unpack_from(data)
        if magic!=MAGIC or version!=VERSION or n4+n6>MAX_ROWS or len(data)!=HEADER.size+n4*10+n6*34:
            raise ValueError('invalid header/version/length')
        if expected_digest and hashlib.sha256(data).hexdigest()!=expected_digest:
            raise ValueError('index digest mismatch')
        self.count={4:n4,6:n6}
        self.base={4:HEADER.size,6:HEADER.size+10*n4}
        for v in (4,6):
            prev=-1
            for i in range(self.count[v]):
                lo,hi,c=self.row(v,i)
                if lo<=prev or hi<lo or c not in ISO:
                    raise ValueError('invalid sorted nonoverlapping range')
                prev=hi

    def row(self,v,i):
        n=4 if v==4 else 16
        off=self.base[v]+ROW_SIZES[v]*i
        r=self.data[off:off+ROW_SIZES[v]]
        return int.from_bytes(r[:n],'big'),int.from_bytes(r[n:2*n],'big'),bytes(r[2*n:]).decode('ascii')

    def lookup(self,address):
        try: ip=ipaddress.ip_address(address)
        except ValueError: return None
        if isinstance(ip,ipaddress.IPv6Address) and ip.ipv4_mapped: ip=ip.ipv4_mapped
        if ip.version==4 and any(ip in n for n in SPECIAL4):return None
        if ip.version==6 and (ip not in GLOBAL6 or any(ip in n for n in SPECIAL6)):return None
        v,k=ip.version,int(ip)
        lo,hi=0,self.count[v]
        while lo<hi:
            mid=(lo+hi)//2
            if self.row(v,mid)[0]<=k:lo=mid+1
            else:hi=mid
        if lo==0:return None
        a,b,c=self.row(v,lo-1)
        return c if a<=k<=b else None

    def country(self,explicit,resolved):
        if explicit in ISO:return explicit
        candidates=[self.lookup(x) for x in resolved]
        return candidates[0] if candidates and candidates[0] and len(set(candidates))==1 else None


def selftest():
    fixture=b'8.8.8.0,8.8.8.255,US\n9.9.9.0,9.9.9.255,CH\n10.0.0.0,10.255.255.255,US\n192.0.2.0,192.0.2.255,JP\n2001:db8::,2001:db8::ffff,DE\n2606:4700::,2606:4700::ffff,US\n2a00:1450::,2a00:1450::ffff,GB\n'
    data,_=build(fixture,hashlib.sha1(fixture).hexdigest()); lookup=CountryIndex(data)
    tests=[('8.8.8.0','US'),('8.8.8.255','US'),('8.8.9.0',None),('9.9.9.1','CH'),('10.0.0.1',None),('192.0.2.1',None),('::ffff:8.8.8.8','US'),('2001:db8::1',None),('2606:4700::1','US'),('2606:4700::ffff','US'),('2606:4700::1:0',None),('2a00:1450::1','GB'),('fc00::1',None),('::1',None),('unresolved.example',None)]
    for ip,want in tests:assert lookup.lookup(ip)==want,(ip,want)
    for a,res,want in [('SG',['8.8.8.8'],'SG'),(None,['8.8.8.8','2606:4700::1'],'US'),(None,['8.8.8.8','9.9.9.9'],None),(None,['8.8.8.8','10.0.0.1'],None),(None,[],None),('ZZ',['9.9.9.9'],'CH')]:assert lookup.country(a,res)==want
    for bad in (data[:-1],data[:5],b'BAD!'+data[4:],data[:HEADER.size+8]+b'ZZ'+data[HEADER.size+10:]):
        try:CountryIndex(bad)
        except ValueError:pass
        else:raise AssertionError('malformed index accepted')
    for bad in (b'8.8.8.0,8.8.8.255,US\n8.8.8.128,8.8.9.0,NL\n',b'8.8.8.0,8.8.8.255,NOTCOUNTRY\n'):
        try:build(bad,hashlib.sha1(bad).hexdigest())
        except ValueError:pass
        else:raise AssertionError('malformed source accepted')
    return data


def main():
    parser=argparse.ArgumentParser();parser.add_argument('source',type=pathlib.Path);parser.add_argument('output',type=pathlib.Path);parser.add_argument('--sha1',required=True);args=parser.parse_args()
    fixture=selftest();(args.output.parent/'synthetic-country-fixture.bin').write_bytes(fixture); print('27 synthetic checks passed (lookup/precedence/invalid format/source)')
    raw=gzip.decompress(args.source.read_bytes()); start=time.perf_counter();data,counts=build(raw,args.sha1); print('source sha256',hashlib.sha256(raw).hexdigest(),'counts',counts,'derived',len(data),'build sec',round(time.perf_counter()-start,3)); args.output.write_bytes(data); print('index sha256',hashlib.sha256(data).hexdigest(),'gzip size',len(gzip.compress(data,mtime=0))); start=time.perf_counter(); idx=CountryIndex(data,hashlib.sha256(data).hexdigest()); print('validation sec',round(time.perf_counter()-start,3)); start=time.perf_counter();
    for _ in range(1000):idx.lookup('8.8.8.8');idx.lookup('2606:4700:4700::1111')
    print('2000 lookup sec',round(time.perf_counter()-start,3));print('public sample only',[ (a,idx.lookup(a)) for a in ('8.8.8.8','1.0.0.1','2606:4700:4700::1111','2001:4860:4860::8888')])

if __name__=='__main__':main()
