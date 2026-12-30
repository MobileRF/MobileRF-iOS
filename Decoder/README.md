# MobileRF pulse decoder

Android and iOS build the same C sources. Edit the Android Decoder directory and run
`ios/sync-assets.sh` from the parent workspace. Each repository includes the full
source so builds do not fetch code. When the list of translation units changes,
update the iOS target's C sources and remove obsolete copies after reviewing the diff.

The [rtl_433 source snapshot](https://github.com/merbanan/rtl_433/tree/aff30156f48c5216af516bf19109d8c1672408fc)
is included under rtl433 with original notices, AUTHORS and COPYING. See each file
for licensing. MobileRF integration is GPL-2.0-or-later. Regenerate with
`python3 vendor.py /path/to/clean/rtl_433` at the revision pinned in vendor.py.

The registry contains 361 default-enabled OOK and FSK pulse decoders.
It excludes protocols needing custom initialization, process-wide caches,
IQ, LoRa or PSK. A registered decoder may require a bit rate, deviation, bandwidth
or pulse sequence the selected CC1101 profile cannot deliver.

Feed one expanded MobileRF P packet at a time. Keep the state private to one
recording. Both hosts finish the pending burst on sequence discontinuity,
idle status or EOF. The bridge uses microsecond widths, separates bursts at
25 ms or 1200 pairs and applies decoder priority before returning JSON lines.
Reports are informational and never drive the transmitter.

Run the OOK Rubicson and FSK ThermoPro checks from this directory:

```sh
cmake -S . -B build
cmake --build build
./build/check_decoder
```
