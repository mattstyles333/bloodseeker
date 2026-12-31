# Benchmarks

> **Read first:** Bloodseeker is still young and is not yet a full drop-in replacement for OpenSearch or Elasticsearch. Before writing or migrating, read [the destructive gaps](api-compatibility.md#destructive-gaps-read-before-writing) (positive `refresh_interval` values and multi-node clusters do not pin unrefreshed writes), [the limits](api-compatibility.md#known-limits), and [upgrading Bloodseeker](api-compatibility.md#upgrading-bloodseeker) (never share a data directory across binary generations after writes). Keep your source cluster and data until you have checked your own workload.

Four dated, single-run benchmark sets are recorded below. They are kept in separate sections so numbers from different commits and workloads are never conflated.

## 31 December 2026: Matched single-store catalogue benchmark & BM25 score parity (`d654f64`, Blood `0.0.28`)

A matched three-engine comparison between Bloodseeker [`d654f64`](https://github.com/mattstyles333/bloodseeker/commit/d654f645ee366b7537e819f72e7f15e974da8b68), OpenSearch `2.19.2`, and Elasticsearch `8.17.4` on a 12,338-document single-shard catalogue (`333,521` indexed documents including nested objects). Each engine ran pinned to 4 logical CPUs / 8 GiB RAM / 0 swap on shared AMD EPYC 7451 x86-64 hardware, with `3 GiB` JVM heaps for OpenSearch and Elasticsearch.

### Binary & footprint

- **Commit:** [`d654f64`](https://github.com/mattstyles333/bloodseeker/commit/d654f645ee366b7537e819f72e7f15e974da8b68) (tree `e2e59e52ea704affcd9393d5c1984b47a65bf24b`)
- **Toolchain:** Blood `0.0.28` release build (`--release --opt 3 --lto thin`)
- **Artifact:** `9.4 MiB` (`9,887,768` bytes) single binary, SHA-256 `0369b261c266e151f12162d60f51369f0ea9f5a1dd21274e119f73aed83da266`

### Startup, indexing & memory

| Metric | Bloodseeker `d654f64` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Cold startup | **35.1 ms** | 9,606.0 ms (274× slower) | 20,534.5 ms (585× slower) |
| Full indexing (`_bulk` + `_refresh` + `_forcemerge` + `_flush`) | **20.35 s** | 87.52 s (4.30× slower) | 80.83 s (3.97× slower) |
| — `_bulk` | 16.98 s | 82.77 s | 79.36 s |
| — `_refresh` | 551 ms | 4.18 s | 1.21 s |
| — `_forcemerge` | 2.81 s | 325 ms | 70.0 ms |
| — `_flush` | 0.65 ms | 7.78 ms | 5.40 ms |
| Peak RSS (`VmHWM`) | **744 MiB** (`761,572 KiB`) | 3,457 MiB (`3,539,524 KiB`) | —\* |

Bloodseeker used **4.6× lower** peak RSS (`78.5%` less memory) than OpenSearch `2.19.2`.

\* The Elasticsearch launcher wrapper did not expose child JVM peak RSS; both OpenSearch and Elasticsearch were configured with `3 GiB` JVM heaps.

### Query & analytics latency

All timings are `p50 / p95` in milliseconds unless noted otherwise.

| Query pattern | Bloodseeker `d654f64` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Base category grid (`3,654` hits) | **5.42 / 8.67** | 32.54 / 41.17 | 21.78 / 39.58 |
| 1 facet filter (`2,200` hits) | **5.91 / 7.68** | 30.23 / 37.74 | 24.62 / 36.24 |
| 2 facet filters (`843` hits) | **5.36 / 7.26** | 27.83 / 34.38 | 22.16 / 30.45 |
| 3 facet filters (`519` hits) | **6.26 / 8.33** | 30.51 / 39.97 | 22.00 / 39.45 |
| Facets only (`size: 0`, 2 filters) | **4.54 / 5.92** | 18.54 / 25.20 | 17.44 / 25.90 |
| Search without aggregations (`843` hits) | **1.75 / 2.36** | 14.49 / 18.55 | 11.17 / 18.26 |
| `_count` (`843` hits) | **1.16 / 1.54** | 6.40 / 9.28 | 5.99 / 9.65 |
| Repeated category grid (cached runs 2–5 range) | **0.58–0.83** | 16.42–29.30 | 17.02–26.71 |
| Unseen nested range filter (first / repeat p50) | **10.99 / 9.51** | 29.78 / 27.63 | 23.12 / 22.94 |
| 2 facet filters + nested range (first / repeat p50) | **16.59 / 6.10** | 22.98 / 28.76 | 24.18 / 30.32 |
| Post-index `_mtermvectors` (warm p50 / p95) | **0.61 / 1.49** | 2.50 / 3.61 | 2.83 / 4.08 |
| Post-index `_stats` (single request) | **0.42** | 22.97 | 25.47 |

### Result & BM25 score parity (`d654f64` vs OpenSearch `2.19.2`)

The separate BM25 score-parity run indexed `12,338` root catalogue documents (`333,527` indexed documents including nested objects, vs `333,521` in the three-engine timing run above).

- **Direct raw comparisons:** all `14` checks (hit counts, requested aggregation buckets, and hit order) matched exactly across Bloodseeker, OpenSearch, and Elasticsearch; `_mtermvectors` returned matching `12,338` field doc counts and consistent `field_statistics: false`/default term details on all three engines.
- **Full-text BM25 scoring:** across `12` full-text catalogue queries running `13` scored fields per query (`156` per-field queries, `0` errors):
  - `12 / 12` exact total hit counts (`11` matching queries, `1` zero-hit query).
  - On all `11 / 11` matching queries: **100% top-10 overlap**, **100% identical page positions** (`24/24` on all 10 multi-hit queries and `1/1` on the single-hit query), BM25 score ratio **`min = 1.0 / median = 1.0 / max = 1.0`**, and **`0.0` field-sum score error**.
- **Analysed field tokenization:** across all `16` analysed fields (`15` test strings each): `0` term diffs, `0` position diffs, `0` `positionLength` diffs, and `0` offset diffs.
- **Stored token streams:** across reference leader documents (`41` docs across 13 fields, `37` docs across 3 whitespace fields): `0` absent docs, `0` term/position/offset diffs, and `0/0` token-count delta.

## 30 December 2026: Matched single-store catalogue benchmark & BM25 score parity (`84c1104`, Blood `0.0.28`)

A matched three-engine comparison between Bloodseeker [`84c1104`](https://github.com/mattstyles333/bloodseeker/commit/84c11044e1941acab58a293945973ee72ca07c9e), OpenSearch `2.19.2`, and Elasticsearch `8.17.4` on a 12,338-document single-shard catalogue (`333,521` indexed documents including nested objects). Each engine ran pinned to 4 logical CPUs / 8 GiB RAM / 0 swap on shared AMD EPYC 7451 x86-64 hardware, with `3 GiB` JVM heaps for OpenSearch and Elasticsearch.

### Binary & footprint

- **Commit:** [`84c1104`](https://github.com/mattstyles333/bloodseeker/commit/84c11044e1941acab58a293945973ee72ca07c9e) (tree `6aa8812587854bcb1549775eeb8449713363dc7d`)
- **Toolchain:** Blood `0.0.28` release build (`--release --opt 3 --lto thin`)
- **Artifact:** `9.2 MiB` (`9,698,984` bytes) single binary, SHA-256 `b5ffacce7cecc61c5839e29c45081e33f4c2a61dd2cd64d5dadb9ad6127e93d3`

### Startup, indexing & memory

| Metric | Bloodseeker `84c1104` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Cold startup | **27.4 ms** | 11,042.2 ms (403× slower) | 23,042.9 ms (841× slower) |
| Full indexing (`_bulk` + `_refresh` + `_forcemerge` + `_flush`) | **26.86 s** | 97.94 s (3.65× slower) | 107.34 s (4.00× slower) |
| — `_bulk` | 22.15 s | 91.49 s | 99.20 s |
| — `_refresh` | 622 ms | 6.05 s | 7.83 s |
| — `_forcemerge` | 4.07 s | 159 ms | 65.8 ms |
| — `_flush` | 0.53 ms | 7.66 ms | 7.69 ms |
| Peak RSS (`VmHWM`) | **708 MiB** (`724,940 KiB`) | 3,453 MiB (`3,535,928 KiB`) | —\* |

Bloodseeker used **4.9× lower** peak RSS (`79.5%` less memory) than OpenSearch `2.19.2`.

\* The Elasticsearch launcher wrapper did not expose child JVM peak RSS; both OpenSearch and Elasticsearch were configured with `3 GiB` JVM heaps.

### Query & analytics latency

All timings are `p50 / p95` in milliseconds unless noted otherwise.

| Query pattern | Bloodseeker `84c1104` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Base category grid (`3,654` hits) | **8.47 / 16.60** | 20.75 / 32.75 | 27.51 / 39.25 |
| 1 facet filter (`2,200` hits) | **11.39 / 16.21** | 23.71 / 36.67 | 26.07 / 38.33 |
| 2 facet filters (`843` hits) | **8.76 / 12.40** | 19.03 / 30.43 | 23.07 / 43.31 |
| 3 facet filters (`519` hits) | **6.47 / 11.61** | 24.08 / 33.03 | 30.69 / 39.67 |
| Facets only (`size: 0`, 2 filters) | **7.34 / 10.43** | 16.47 / 19.88 | 19.02 / 26.42 |
| Search without aggregations (`843` hits) | **2.84 / 3.37** | 12.79 / 16.26 | 15.47 / 19.68 |
| `_count` (`843` hits) | **1.52 / 1.81** | 7.23 / 9.30 | 7.03 / 10.15 |
| Repeated category grid (cached runs 2–5 range) | **1.36–1.89** | 14.59–15.66 | 21.25–36.36 |
| Unseen nested range filter (first / repeat p50) | **10.86 / 11.91** | 21.86 / 20.98 | 31.32 / 42.98 |
| 2 facet filters + nested range (first / repeat p50) | **15.28 / 6.74** | 18.61 / 18.10 | 26.30 / 25.02 |
| Post-index `_mtermvectors` (warm p50 / p95) | **0.87 / 2.10** | 3.16 / 5.44 | 4.33 / 6.48 |
| Post-index `_stats` (single request) | **0.73** | 20.86 | 26.96 |

### Result & BM25 score parity (`84c1104` vs OpenSearch `2.19.2`)

The separate BM25 score-parity run indexed `12,338` root catalogue documents (`333,527` indexed documents including nested objects, vs `333,521` in the three-engine timing run above).

- **Direct raw comparisons:** all `14` checks (hit counts, requested aggregation buckets, and hit order) matched exactly across Bloodseeker, OpenSearch, and Elasticsearch; `_mtermvectors` returned matching `12,338` field doc counts and consistent `field_statistics: false`/default term details on all three engines.
- **Full-text BM25 scoring:** across `12` full-text catalogue queries running `13` scored fields per query (`156` per-field queries, `0` errors):
  - `12 / 12` exact total hit counts (`11` matching queries, `1` zero-hit query).
  - On all `11 / 11` matching queries: **100% top-10 overlap**, **100% identical page positions** (`24/24` on all 10 multi-hit queries and `1/1` on the single-hit query), BM25 score ratio **`min = 1.0 / median = 1.0 / max = 1.0`**, and **`0.0` field-sum score error**.
- **Analysed field tokenization:** across all `16` analysed fields (`15` test strings each): `0` term diffs, `0` position diffs, `0` `positionLength` diffs, and `0` offset diffs.
- **Stored token streams:** across reference leader documents (`41` docs across 13 fields, `37` docs across 3 whitespace fields): `0` absent docs, `0` term/position/offset diffs, and `0/0` token-count delta.

## 29 December 2026: Matched single-store catalogue benchmark & BM25 score parity (`02d1b27`, Blood `0.0.26`)

A matched three-engine comparison between Bloodseeker [`02d1b27`](https://github.com/mattstyles333/bloodseeker/commit/02d1b27eed90df3482c3698e48e93c77f3ae52ac), OpenSearch `2.19.2`, and Elasticsearch `8.17.4` on a 12,338-document single-shard catalogue (`333,521` indexed documents including nested objects). Each engine ran pinned to 4 logical CPUs / 8 GiB RAM / 0 swap on shared AMD EPYC 7451 x86-64 hardware, with `3 GiB` JVM heaps for OpenSearch and Elasticsearch.

### Binary & footprint

- **Commit:** [`02d1b27`](https://github.com/mattstyles333/bloodseeker/commit/02d1b27eed90df3482c3698e48e93c77f3ae52ac) (tree `21d87505da5e008e3ce3135a6eedda216684c676`)
- **Toolchain:** Blood `0.0.26` release build
- **Artifact:** `8.9 MiB` (`9,336,256` bytes) single binary, SHA-256 `19521385214c5ec4834fc1329dd2ed9016089285db0a893025a806b7615d25e8`

### Startup, indexing & memory

| Metric | Bloodseeker `02d1b27` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Cold startup | **31.2 ms** | 11,040.7 ms (354× slower) | 22,741.1 ms (729× slower) |
| Full indexing (`_bulk` + `_refresh` + `_forcemerge` + `_flush`) | **33.71 s** | 93.83 s (2.78× slower) | 103.01 s (3.06× slower) |
| — `_bulk` | 27.91 s | 88.36 s | 95.82 s |
| — `_refresh` | 623 ms | 5.13 s | 6.69 s |
| — `_forcemerge` | 5.15 s | 134 ms | 207 ms |
| — `_flush` | 7.6 ms | 7.2 ms | 8.9 ms |
| Peak RSS (`VmHWM`) | **694 MiB** (`711,076 KiB`) | 3,460 MiB (`3,542,700 KiB`) | —\* |

Bloodseeker used **5.0× lower** peak RSS (`79.9%` less memory) than OpenSearch `2.19.2`.

\* The Elasticsearch launcher wrapper did not expose child JVM peak RSS; both OpenSearch and Elasticsearch were configured with `3 GiB` JVM heaps.

### Query & analytics latency

All timings are `p50 / p95` in milliseconds unless noted otherwise.

| Query pattern | Bloodseeker `02d1b27` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Base category grid (`3,654` hits) | **12.80 / 19.45** | 23.12 / 34.97 | 23.61 / 36.72 |
| 1 facet filter (`2,200` hits) | **12.52 / 18.81** | 23.66 / 37.62 | 22.48 / 45.26 |
| 2 facet filters (`843` hits) | **6.45 / 13.00** | 25.18 / 30.83 | 21.49 / 31.12 |
| 3 facet filters (`519` hits) | **7.93 / 11.66** | 25.58 / 31.59 | 24.62 / 44.26 |
| Facets only (`size: 0`, 2 filters) | **7.95 / 11.51** | 15.15 / 22.85 | 18.26 / 31.70 |
| Search without aggregations (`843` hits) | **2.00 / 3.29** | 13.65 / 16.66 | 13.47 / 18.81 |
| `_count` (`843` hits) | **1.06 / 1.45** | 6.77 / 8.28 | 6.48 / 10.05 |
| Repeated category grid (cached runs 2–5 range) | **0.65–1.04** | 13.77–21.78 | 23.02–31.66 |
| Unseen nested range filter (first / repeat p50) | **11.42 / 9.21** | 31.70 / 31.47 | 24.87 / 24.92 |
| 2 facet filters + nested range (first / repeat p50) | **16.13 / 6.04** | 27.57 / 28.39 | 30.05 / 27.60 |
| Post-index `_mtermvectors` (warm p50 / p95) | **0.86 / 2.10** | 2.68 / 3.50 | 3.93 / 6.43 |
| Post-index `_stats` | **0.65** | 25.70 | 23.73 |

### Result & BM25 score parity (`02d1b27` vs OpenSearch `2.19.2`)

- **Direct raw comparisons:** all `14` checks (hit counts, requested aggregation buckets, and hit order) matched exactly across Bloodseeker, OpenSearch, and Elasticsearch; `_mtermvectors` term details matched identically across all three engines.
- **Full-text BM25 scoring:** across `12` full-text catalogue queries spanning `13` scored fields (`156` per-field queries, `0` errors):
  - `12 / 12` exact total hit counts (`11` matching queries, `1` zero-hit query).
  - On all `11 / 11` matching queries: **100% top-10 overlap**, **100% identical page positions** (`24/24` on all 10 multi-hit queries and `1/1` on the single-hit query), BM25 score ratio **`min = 1.0 / median = 1.0 / max = 1.0`**, and **`0.0` field-sum score error**.
- **Analysed field tokenization:** across all `16` analysed fields (`15` test strings each): `0` term diffs, `0` position diffs, `0` `positionLength` diffs, and `0` offset diffs.
- **Stored token streams:** across reference leader documents (`41` docs across 13 fields, `37` docs across 3 whitespace fields): `0` absent docs, `0` term/position/offset diffs, and `0/0` token-count delta.

## 28 December 2026: Nine-view Magento 2.4.9 full reindex & 992-search run (`222dab4`)

Earlier measured results for one Magento 2.4.9 catalogue workload with patched ElasticSuite 2.12.3.1, covering 72,090 store-product records across nine views.

### Summary

Median search latency fell **84.37% versus OpenSearch 2.19.2** and **78.79% versus Elasticsearch 8.17.4** — to **1.19 ms**, from 7.59 ms and 5.59 ms. Reference-to-Bloodseeker median latency ratios were 6.40× and 4.71×. A full search reindex took **168.0 s**, versus 445.8 s and 248.4 s (62.3% and 32.4% shorter).

| Engine | Search median (ms) | Search p95 (ms) | Full reindex (s) |
| --- | ---: | ---: | ---: |
| Bloodseeker `222dab4` | 1.186609 | 15.035152 | 168.0 |
| OpenSearch 2.19.2 | 7.592797 | 35.715103 | 445.8 |
| Elasticsearch 8.17.4 | 5.593657 | 27.257442 | 248.4 |

Search figures are over all 992 `POST /_search` requests per engine. p95 is nearest-rank.

### Request breakdown

Timing starts at the HTTP proxy before the request body is read and ends when the full upstream response arrives. It excludes returning data to PHP and page rendering. All 992 `POST /_search` requests per engine returned HTTP 200 with the same sequence of query, filter, sort, offset and size fingerprints. Excluded from timing: 17 `HEAD` requests and the readiness `GET`.

The 992 searches were:

- **811 size-zero requests** (`size: 0`).
- **181 hit requests**: 154 category listing pages of size 12 and 27 requests of size 101. Across the 154 listing pages, all three engines returned identical result order, SQL-loaded IDs, facets and filter groups.

| Engine | All 992 median / p95 (ms) | Size-zero 811 median / p95 (ms) | Hit 181 median / p95 (ms) |
| --- | ---: | ---: | ---: |
| Bloodseeker | 1.186609 / 15.035152 | 0.9675 / 10.5028 | 6.3744 / 23.9825 |
| OpenSearch 2.19.2 | 7.592797 / 35.715103 | 6.8967 / 13.8493 | 23.2959 / 50.9424 |
| Elasticsearch 8.17.4 | 5.593657 / 27.257442 | 5.0149 / 10.1342 | 20.1347 / 44.8594 |

Elasticsearch had the lower p95 on the size-zero subset (10.13 ms versus 10.50 ms for Bloodseeker); Bloodseeker's median on that subset was 0.97 ms versus 5.01 ms.

### Full reindex

The full reindex runs the complete Magento CLI command:

```sh
bin/magento indexer:reindex catalogsearch_fulltext
```

The reindex ran with 3 Magento workers × 2 handles, bulk batches of 1,000 and 145 bulk requests per engine; all bulk requests completed without item errors. Wall time runs from the start of the command through the final merge and includes Magento, PHP, database and engine work: 168.0 s for Bloodseeker `222dab4`, 445.8 s for OpenSearch 2.19.2 and 248.4 s for Elasticsearch 8.17.4. All nine views finished with identical ID and source fingerprints across the three engines.

### Result checks

- **154 category listing pages**: identical result order, SQL-loaded IDs, facets and filter groups on all three engines.
- **108-search check**: all three engines agreed on ordered IDs, totals and facets; 31 queries had score differences above a relative `1e-5`.
- **Full reindex**: identical nine-view ID and source fingerprints on all three engines.
- **Content, not write metadata**: equal IDs and sources do not imply identical write semantics. The Java engines increment versions on the initial missing deletes, leaving documents at version 2 on OpenSearch and Elasticsearch versus version 1 on Bloodseeker.

### Provenance (`222dab4`)

- **Measured code:** Bloodseeker commit [`222dab4`](https://github.com/mattstyles333/bloodseeker/commit/222dab409c8db40eba4c2fc0bfc712de267b9186) ([#119](https://github.com/mattstyles333/bloodseeker/pull/119)); tree `4d52d82554d94a3adca30cca26e9aca78047318c`; binary SHA-256 `eeb6f55cf3f1df69c6d89c163e77abe70a3359c277c3dad901af50ef1a673580`. Compared with OpenSearch 2.19.2 and Elasticsearch 8.17.4.

## Method and limits

- **Hardware:** shared AMD EPYC 7451 x86-64 host. On the 29, 30 and 31 December runs, each engine ran pinned to 4 logical CPUs (`8 GiB` RAM, no swap, `3 GiB` JVM heaps); on the 28 December nine-view Magento run, the whole stack was pinned together to 4 logical CPUs (`8 GiB` engine limit, no swap, `3 GiB` JVM heaps).
- **Procedure:** all timings are single runs on shared hardware, so small differences may not repeat. For the 28 December 2026 run, per-engine data copies were reopened before the listing run with one fresh PHP process per store in order and no discarded warm-up.
- **Search scope:** timings cover HTTP request/response latency and exclude storefront page rendering. They do not claim concurrency, high-throughput saturation, or general behaviour for every query or dataset.
- **Reindex scope (28 December 2026):** the full CLI command includes Magento, PHP, database and engine work through the final merge.
- **Data and tooling:** the test catalogue and benchmark tooling are private; only aggregate measurements are published here. No product data, shop identifiers, or fixture details are included.
- **Architecture:** ARM64 builds and passes the full proof suite in CI, with no ARM64 latency timing measured yet.
