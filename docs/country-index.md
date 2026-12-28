# Offline country flags

The client includes a deterministic LFCI v1 binary range table derived from
DB-IP IP to Country Lite (December 2026), licensed CC BY 4.0.
https://db-ip.com/db/download/ip-to-country-lite

Regenerate explicitly during an authorized release from the provider's source:
```sh
python3 Scripts/country_index.py dbip-country-lite-2026-12.csv.gz /tmp/country-v1.bin \
  --sha1 54e57bdfda449e0be2dc91c3331e1a6aa6f5d7ac
shasum -a 256 /tmp/country-v1.bin
```
This command operates only on a local downloaded source and produces a synthetic
fixture alongside the output. The provider publishes checksums of the decompressed
CSV. Raw SHA-256 e6737dffa9fa0b5586ae25ccfebfd8fcc3d81bcc85e842735d414495a1c50fa0.
The pinned index SHA-256 is
0a59266fff0ef3289ff8463662b853a7aac2a7e4c18ea372886095040a5bd4a0
(15,376,616 bytes, 366,656 IPv4 and 344,412 IPv6 records).
Update the bundled resource, its digest in CountryIndex.swift, packaging script,
and attribution date together. No runtime database download is performed.

Source labels take precedence over approximate ingress IP lookup. Only actual valid
ISO regional-indicator flags, whole country names or leading delimited uppercase
ISO tags qualify. Conflicting labels are neutral. Unknown domains, private or
reserved addresses, missing or corrupt databases are neutral. The client never
makes extra DNS requests for flags. No geolocation request is sent to any service.
The present client DNS resolution has no cache exposing a bounded result lifetime
for this UI, so unlabeled DNS endpoints remain neutral. Flag icons use native
macOS regional-indicator emoji, not bundled artwork. Flag country does not prove
actual VPN exit location. No changes were made to routing geoip.dat or connection.
