# Benchmarks

> **Read first:** Bloodseeker is not yet a full drop-in replacement for OpenSearch or Elasticsearch. Before writing or migrating, read [the destructive gaps](api-compatibility.md#destructive-gaps-read-before-writing), [the limits](api-compatibility.md#known-limits) and [upgrading Bloodseeker](api-compatibility.md#upgrading-bloodseeker). A missing or misspelt query in `_delete_by_query` can delete every document in the target (up to 1,000,000), URL `?max_docs=` is ignored, and different binary generations must never share data after writes. Keep your source cluster and data until you have checked your own workload.

These are measured results from 28 December 2026 for one Magento 2.4.9 catalogue workload with patched ElasticSuite 2.12.3.1, covering 72,090 store-product records across nine views. They are single runs on shared x86-64 hardware and not a general claim for every query, dataset or deployment.

## Summary

Median search latency fell **84.37% versus OpenSearch 2.19.2** and **78.79% versus Elasticsearch 8.17.4** — to **1.19 ms**, from 7.59 ms and 5.59 ms. Reference-to-Bloodseeker median latency ratios were 6.40× and 4.71×. A full search reindex took **168.0 s**, versus 445.8 s and 248.4 s (62.3% and 32.4% shorter).

| Engine | Search median (ms) | Search p95 (ms) | Full reindex (s) |
| --- | ---: | ---: | ---: |
| Bloodseeker `222dab4` | 1.186609 | 15.035152 | 168.0 |
| OpenSearch 2.19.2 | 7.592797 | 35.715103 | 445.8 |
| Elasticsearch 8.17.4 | 5.593657 | 27.257442 | 248.4 |

Search figures are over all 992 `POST /_search` requests per engine. p95 is nearest-rank.

## Request breakdown

The workload covers 72,090 store-product records across nine views. Timing starts at the HTTP proxy before the request body is read and ends when the full upstream response arrives. It excludes returning data to PHP and page rendering. All 992 `POST /_search` requests per engine returned HTTP 200 with the same sequence of query, filter, sort, offset and size fingerprints. Excluded from timing: 17 `HEAD` requests and the readiness `GET`.

The 992 searches were:

- **811 size-zero requests** (`size: 0`).
- **181 hit requests**: 154 category listing pages of size 12 and 27 requests of size 101. Across the 154 listing pages, all three engines returned identical result order, SQL-loaded IDs, facets and filter groups.

| Engine | All 992 median / p95 (ms) | Size-zero 811 median / p95 (ms) | Hit 181 median / p95 (ms) |
| --- | ---: | ---: | ---: |
| Bloodseeker | 1.186609 / 15.035152 | 0.9675 / 10.5028 | 6.3744 / 23.9825 |
| OpenSearch 2.19.2 | 7.592797 / 35.715103 | 6.8967 / 13.8493 | 23.2959 / 50.9424 |
| Elasticsearch 8.17.4 | 5.593657 / 27.257442 | 5.0149 / 10.1342 | 20.1347 / 44.8594 |

Elasticsearch had the lower p95 on the size-zero subset (10.13 ms versus 10.50 ms for Bloodseeker); Bloodseeker's median on that subset was 0.97 ms versus 5.01 ms.

## Full reindex

The full reindex runs the complete Magento CLI command:

```sh
bin/magento indexer:reindex catalogsearch_fulltext
```

The reindex ran with 3 Magento workers × 2 handles, bulk batches of 1,000 and 145 bulk requests per engine; all bulk requests completed without item errors. Wall time runs from the start of the command through the final merge and includes Magento, PHP, database and engine work: 168.0 s for Bloodseeker `222dab4`, 445.8 s for OpenSearch 2.19.2 and 248.4 s for Elasticsearch 8.17.4. All nine views finished with identical ID and source fingerprints across the three engines.

## Result checks

- **154 category listing pages**: identical result order, SQL-loaded IDs, facets and filter groups on all three engines.
- **108-search check**: all three engines agreed on ordered IDs, totals and facets; 31 queries had score differences above a relative `1e-5`.
- **Full reindex**: identical nine-view ID and source fingerprints on all three engines.
- **Content, not write metadata**: equal IDs and sources do not imply identical write semantics. The Java engines increment versions on the initial missing deletes, leaving documents at version 2 on OpenSearch and Elasticsearch versus version 1 on Bloodseeker.

## Method and limits

- **Measured code:** Bloodseeker commit [`222dab4`](https://github.com/mattstyles333/bloodseeker/commit/222dab409c8db40eba4c2fc0bfc712de267b9186) ([#119](https://github.com/mattstyles333/bloodseeker/pull/119)); tree `4d52d82554d94a3adca30cca26e9aca78047318c`; binary SHA-256 `eeb6f55cf3f1df69c6d89c163e77abe70a3359c277c3dad901af50ef1a673580`. Compared with OpenSearch 2.19.2 and Elasticsearch 8.17.4.
- **Hardware:** shared AMD EPYC 7451 x86-64 host. The whole stack was pinned together to four logical CPUs; engine limit 8 GiB with no swap; JVM heaps 3 GiB.
- **Procedure:** per-engine data copies were reopened before the listing run; one fresh PHP process per store, in order; no discarded warm-up. All timings are single runs, so small differences may not repeat.
- **Search scope:** timing covers the proxy-to-engine request and excludes returning data to PHP and page rendering. It is not end-to-end storefront page time, and it does not measure concurrency or throughput.
- **Reindex scope:** the full CLI command includes Magento, PHP, database and engine work through the final merge.
- **Data and tooling:** the test catalogue and benchmark tooling are private; only aggregate measurements are published here. No product data, shop identifiers or fixture details are included.
- **Architecture:** no ARM64 timing was measured.
