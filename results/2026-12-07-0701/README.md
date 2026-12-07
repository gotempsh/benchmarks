# Results 2026-12-07-0701

Produced by `./bench.sh run`. Raw oha reports and resource samples are next to this file.

## How this run differed from `./bench.sh all`

- **Temps build:** `554405a29` is `main` plus two proxy changes, the
  access-log writer (gotempsh/temps#2312, merged since) and zstd/brotli
  response compression (gotempsh/temps#2325). It was installed over a nightly
  release, as `TEMPS_BINARY` does.
- **Hosts:** the two hosts already existed, so the run used `.state/hosts`
  (bring your own hosts). Temps was installed earlier with the same official
  installer in quick mode, every prompt at its default. Before the ClickHouse
  configurations, a tuning file left in the ClickHouse container by an earlier
  experiment was removed, so ClickHouse ran with the installer's stock
  settings.
- **Order:** `timescaledb-proxy-off` ran first, then `clickhouse-proxy-off`,
  `timescaledb-proxy-on` and `clickhouse-proxy-on`, all on the same pair of
  hosts.
- **Access-log counts for `timescaledb-proxy-off`** were recounted afterwards
  over each test's start to 25 s after its end. Temps stamps a log row when its
  batch is written, up to 5 s after the request, and that first configuration
  ran before `run-suite.sh` waited for the last batch.

## Side by side

### fixed-1000

| Configuration | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| clickhouse-proxy-off | 997 | 57 | 96 | 129 | 0 / 0 | 107% | 1069 µs | 124 MB | 27% | 59% | complete |
| clickhouse-proxy-on | 996 | 57 | 98 | 122 | 0 / 0 | 100% | 1001 µs | 131 MB | 28% | 64% | complete |
| timescaledb-proxy-off | 996 | 59 | 119 | 165 | 0 / 0 | 112% | 1128 µs | 137 MB | 23% | 58% | complete |
| timescaledb-proxy-on | 995 | 63 | 244 | 347 | 0 / 0 | 110% | 1109 µs | 138 MB | 27% | 70% | complete |

### fixed-2000

| Configuration | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| clickhouse-proxy-off | 1,992 | 60 | 112 | 180 | 0 / 0 | 166% | 831 µs | 123 MB | 40% | 81% | complete |
| clickhouse-proxy-on | 1,993 | 78 | 564 | 915 | 0 / 0 | 161% | 809 µs | 123 MB | 36% | 90% | complete |
| timescaledb-proxy-off | 1,993 | 63 | 127 | 181 | 0 / 0 | 168% | 844 µs | 131 MB | 38% | 80% | complete |
| timescaledb-proxy-on | 1,988 | 78 | 367 | 514 | 0 / 0 | 160% | 804 µs | 124 MB | 50% | 93% | complete |

### sat-1

| Configuration | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| clickhouse-proxy-off | 3,367 | 275 | 662 | 877 | 0 / 0 | 215% | 638 µs | 128 MB | 57% | 99% | complete |
| clickhouse-proxy-on | 2,857 | 337 | 670 | 967 | 0 / 0 | 190% | 664 µs | 132 MB | 36% | 98% | complete |
| timescaledb-proxy-off | 3,196 | 297 | 661 | 858 | 0 / 0 | 215% | 672 µs | 140 MB | 61% | 99% | complete |
| timescaledb-proxy-on | 2,802 | 346 | 688 | 987 | 0 / 0 | 188% | 673 µs | 138 MB | 47% | 99% | complete |

### enc-gzip

| Configuration | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| clickhouse-proxy-off | 3,613 | 267 | 531 | 657 | 0 / 0 | 230% | 637 µs | 148 MB | 36% | 99% | complete |
| clickhouse-proxy-on | 2,911 | 334 | 655 | 823 | 0 / 0 | 190% | 651 µs | 145 MB | 37% | 98% | complete |
| timescaledb-proxy-off | 3,177 | 303 | 611 | 837 | 0 / 0 | 219% | 690 µs | 144 MB | 56% | 99% | complete |
| timescaledb-proxy-on | 2,821 | 345 | 668 | 866 | 0 / 0 | 189% | 671 µs | 159 MB | 47% | 99% | complete |

### enc-zstd

| Configuration | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| clickhouse-proxy-off | 3,845 | 249 | 516 | 682 | 0 / 0 | 228% | 593 µs | 124 MB | 41% | 99% | complete |
| clickhouse-proxy-on | 2,918 | 323 | 739 | 962 | 0 / 0 | 186% | 636 µs | 133 MB | 43% | 99% | complete |
| timescaledb-proxy-off | 3,333 | 288 | 598 | 884 | 0 / 0 | 221% | 663 µs | 132 MB | 56% | 99% | complete |
| timescaledb-proxy-on | 2,787 | 349 | 660 | 795 | 0 / 0 | 187% | 671 µs | 138 MB | 47% | 99% | complete |

## Per configuration

### clickhouse-proxy-off

`temps-cli v0.1.0-nightly.20261207.554405a29 (554405a29) built 2026-12-07 06:19:03 UTC`, access log in **clickhouse**, Docker userland proxy **off**; vhp-4c-8gb-amd (4 vCPU, 7418 MB, AMD EPYC-Rome Processor), Ubuntu 26.04.1 LTS, Docker 29.10.1, oha 1.17.0

| Test | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| fixed-1000 | 997 | 57 | 96 | 129 | 0 / 0 | 107% | 1069 µs | 124 MB | 27% | 59% | complete |
| fixed-2000 | 1,992 | 60 | 112 | 180 | 0 / 0 | 166% | 831 µs | 123 MB | 40% | 81% | complete |
| sat-1 | 3,367 | 275 | 662 | 877 | 0 / 0 | 215% | 638 µs | 128 MB | 57% | 99% | complete |
| sat-2 | 3,510 | 273 | 555 | 971 | 0 / 0 | 226% | 644 µs | 131 MB | 37% | 99% | complete |
| enc-identity | 4,230 | 226 | 461 | 763 | 0 / 0 | 220% | 521 µs | 126 MB | 38% | 99% | complete |
| enc-gzip | 3,613 | 267 | 531 | 657 | 0 / 0 | 230% | 637 µs | 148 MB | 36% | 99% | complete |
| enc-br | 3,603 | 266 | 563 | 739 | 0 / 0 | 233% | 646 µs | 138 MB | 37% | 99% | complete |
| enc-zstd | 3,845 | 249 | 516 | 682 | 0 / 0 | 228% | 593 µs | 124 MB | 41% | 99% | complete |

Encoding served: `gzip, deflate, br, zstd` → zstd, `identity` → identity, `gzip` → gzip, `br` → br, `zstd` → zstd

### clickhouse-proxy-on

`temps-cli v0.1.0-nightly.20261207.554405a29 (554405a29) built 2026-12-07 06:19:03 UTC`, access log in **clickhouse**, Docker userland proxy **on**; vhp-4c-8gb-amd (4 vCPU, 7418 MB, AMD EPYC-Rome Processor), Ubuntu 26.04.1 LTS, Docker 29.10.1, oha 1.17.0

| Test | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| fixed-1000 | 996 | 57 | 98 | 122 | 0 / 0 | 100% | 1001 µs | 131 MB | 28% | 64% | complete |
| fixed-2000 | 1,993 | 78 | 564 | 915 | 0 / 0 | 161% | 809 µs | 123 MB | 36% | 90% | complete |
| sat-1 | 2,857 | 337 | 670 | 967 | 0 / 0 | 190% | 664 µs | 132 MB | 36% | 98% | complete |
| sat-2 | 2,927 | 330 | 685 | 982 | 0 / 0 | 186% | 637 µs | 127 MB | 36% | 98% | complete |
| enc-identity | 3,307 | 292 | 583 | 743 | 0 / 0 | 178% | 539 µs | 127 MB | 40% | 99% | complete |
| enc-gzip | 2,911 | 334 | 655 | 823 | 0 / 0 | 190% | 651 µs | 145 MB | 37% | 98% | complete |
| enc-br | 2,740 | 352 | 700 | 952 | 0 / 0 | 192% | 703 µs | 145 MB | 34% | 98% | complete |
| enc-zstd | 2,918 | 323 | 739 | 962 | 0 / 0 | 186% | 636 µs | 133 MB | 43% | 99% | complete |

Encoding served: `gzip, deflate, br, zstd` → zstd, `identity` → identity, `gzip` → gzip, `br` → br, `zstd` → zstd

### timescaledb-proxy-off

`temps-cli v0.1.0-nightly.20261207.554405a29 (554405a29) built 2026-12-07 06:19:03 UTC`, access log in **timescaledb**, Docker userland proxy **off**; vhp-4c-8gb-amd (4 vCPU, 7418 MB, AMD EPYC-Rome Processor), Ubuntu 26.04.1 LTS, Docker 29.10.1, oha 1.17.0

| Test | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| fixed-1000 | 996 | 59 | 119 | 165 | 0 / 0 | 112% | 1128 µs | 137 MB | 23% | 58% | complete |
| fixed-2000 | 1,993 | 63 | 127 | 181 | 0 / 0 | 168% | 844 µs | 131 MB | 38% | 80% | complete |
| sat-1 | 3,196 | 297 | 661 | 858 | 0 / 0 | 215% | 672 µs | 140 MB | 61% | 99% | complete |
| sat-2 | 3,049 | 312 | 689 | 886 | 0 / 0 | 204% | 667 µs | 135 MB | 77% | 99% | complete |
| enc-identity | 3,426 | 279 | 583 | 955 | 0 / 0 | 202% | 591 µs | 139 MB | 68% | 99% | complete |
| enc-gzip | 3,177 | 303 | 611 | 837 | 0 / 0 | 219% | 690 µs | 144 MB | 56% | 99% | complete |
| enc-br | 3,177 | 302 | 628 | 768 | 0 / 0 | 215% | 677 µs | 151 MB | 68% | 100% | complete |
| enc-zstd | 3,333 | 288 | 598 | 884 | 0 / 0 | 221% | 663 µs | 132 MB | 56% | 99% | complete |

Encoding served: `gzip, deflate, br, zstd` → zstd, `identity` → identity, `gzip` → gzip, `br` → br, `zstd` → zstd

### timescaledb-proxy-on

`temps-cli v0.1.0-nightly.20261207.554405a29 (554405a29) built 2026-12-07 06:19:03 UTC`, access log in **timescaledb**, Docker userland proxy **on**; vhp-4c-8gb-amd (4 vCPU, 7418 MB, AMD EPYC-Rome Processor), Ubuntu 26.04.1 LTS, Docker 29.10.1, oha 1.17.0

| Test | req/s | p50 ms | p99 ms | p99.9 ms | non-200 / errors | Temps CPU | Temps CPU per request | Temps memory | Log store CPU | Host CPU | Access log |
|---|---|---|---|---|---|---|---|---|---|---|---|
| fixed-1000 | 995 | 63 | 244 | 347 | 0 / 0 | 110% | 1109 µs | 138 MB | 27% | 70% | complete |
| fixed-2000 | 1,988 | 78 | 367 | 514 | 0 / 0 | 160% | 804 µs | 124 MB | 50% | 93% | complete |
| sat-1 | 2,802 | 346 | 688 | 987 | 0 / 0 | 188% | 673 µs | 138 MB | 47% | 99% | complete |
| sat-2 | 2,411 | 396 | 841 | 1057 | 0 / 0 | 172% | 715 µs | 144 MB | 69% | 99% | complete |
| enc-identity | 3,020 | 318 | 664 | 905 | 0 / 0 | 173% | 573 µs | 140 MB | 58% | 99% | complete |
| enc-gzip | 2,821 | 345 | 668 | 866 | 0 / 0 | 189% | 671 µs | 159 MB | 47% | 99% | complete |
| enc-br | 2,432 | 395 | 811 | 984 | 0 / 0 | 183% | 751 µs | 149 MB | 58% | 99% | complete |
| enc-zstd | 2,787 | 349 | 660 | 795 | 0 / 0 | 187% | 671 µs | 138 MB | 47% | 99% | complete |

Encoding served: `gzip, deflate, br, zstd` → zstd, `identity` → identity, `gzip` → gzip, `br` → br, `zstd` → zstd

