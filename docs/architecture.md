# Architecture

## Packages

| Directory | Package | Responsibility | Workspace deps |
|---|---|---|---|
| `pkg/core` | `seeker_core` | JSON, errors, hashing, codecs, geo, date math, shared types and traits | none |
| `pkg/analysis` | `seeker_analysis` | Char filters, tokenizers, token filters, analyzer registry | core |
| `pkg/vector` | `seeker_vector` | SIMD HNSW, SQ8, RRF | core |
| `pkg/index` | `seeker_index` | Segments, WAL, refresh, merge, mappings, shard routing | core |
| `pkg/query` | `seeker_query` | Query DSL, scoring, scripts, highlight, sort, suggest | core |
| `pkg/agg` | `seeker_agg` | Aggregations and cross-shard reduce | core |
| `pkg/ingest` | `seeker_ingest` | Ingest pipelines, templates, aliases, data streams, ILM/ISM, reindex | core |
| `pkg/sql` | `seeker_sql` | SQL, PPL, EQL | core |
| `pkg/cluster` | `seeker_cluster` | Raft, transport, coordinator, snapshots, config, auth | core |
| `pkg/http_api` | `seeker_http` | REST API and engine wiring | all of the above |
| `pkg/tear_host` | `seeker_tear` | Invariant model checking | core, analysis, vector, index, query, agg, cluster |
| `apps/bloodseeker` | `seeker_cli` | Server and CLI | all engine packages except tear |

`index`, `query`, `agg` and `vector` meet only through the `ShardReader` and `TextAnalyzer` traits in `seeker_core`.

## Write path, WAL and segments

1. A write is routed with Elasticsearch-compatible Murmur3 hashing to a shard.
2. It is framed with CRC32C, appended to the shard WAL (`translog-*.wal`) and synced before it is acknowledged.
3. Refresh turns buffered documents into an immutable segment file. Columns (doc values, nested tables, norms) are stored raw and read straight from `mmap`; postings and all but small term dictionaries are LZ4 blocks. Segments are synced when a commit first names them; until then the WAL covers them.
4. Tiered merge and `_forcemerge` compact segments without changing results. A refresh merges inline past 10 segments per shard. One that itself adds more than 10 (a bulk load) allows up to 32 until the next dirty refresh.
5. On restart the WAL is replayed; a truncated tail frame is ignored.
6. Opening a data directory from an older version upgrades its segments. This is one-way (older binaries cannot read them) and needs spare disk while it runs.

Each write gets an increasing `_seq_no`; `if_seq_no`/`if_primary_term` give optimistic concurrency.

## Host settings

- **`vm.max_map_count`:** each open segment uses 32 mappings, so the common Linux default of 65530 allows about 2,000 open segments, or about 2 million documents bulk-loaded with no search, refresh or flush. Set it to at least 262144, as for Elasticsearch and OpenSearch.
- **`MALLOC_ARENA_MAX`:** the container image sets one arena per CPU, at least 4; do the same when running the binary directly. Unset, glibc allows 8 per CPU, which on 4 CPUs raised peak memory by about a quarter when indexing three stores at once. A cap of 4 on a 96-CPU host more than doubled bulk time.

## Search

- **Query DSL:** full-text, phrase, `query_string`, term-level, compound, nested, geo and script queries, scored with BM25.
- **Aggregations:** metrics (HLL cardinality, KLL percentiles), buckets and pipelines, reduced across shards.
- **Vectors:** HNSW with pre-filtering and `f32x8` SIMD scoring; hybrid results fused with RRF or linear weighting.
- **Ingest:** processors (including Grok and Dissect) run before indexing; `_simulate` runs them without writing.
- **SQL / PPL / EQL:** parsed in `seeker_sql` and translated to engine searches.

## Cluster

Nodes agree on cluster state (indices, routing, aliases, templates, pipelines) through Raft: at most one leader per term. The coordinator scatters a search to shards and reduces the results. Snapshots go to a filesystem repository.

## Invariants

The seven invariants are listed in [`AGENTS.md`](../AGENTS.md) and checked by `bloodseeker-tear` and `bloodseeker proof-suite`.
