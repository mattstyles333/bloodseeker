# bloodseeker (`github.com/mattstyles333/bloodseeker`)

Elasticsearch 8.x / OpenSearch 2.x compatible search, analytics and vector engine in pure Blood `0.0.30`. Apache 2.0, public repo.

## Layout (12 workspace packages)

- `pkg/core` (`seeker_core`): JSON, errors, hashing, codecs, geo, date math, shared types and traits
- `pkg/analysis` (`seeker_analysis`): analyzers, tokenizers, filters
- `pkg/vector` (`seeker_vector`): HNSW, SQ8, hybrid RRF
- `pkg/index` (`seeker_index`): segments, WAL, merge, mappings, shards
- `pkg/query` (`seeker_query`): Query DSL, BM25, scripts, highlight, suggest
- `pkg/agg` (`seeker_agg`): metric, bucket, pipeline aggregations and reducer
- `pkg/ingest` (`seeker_ingest`): pipelines, templates, aliases, data streams, ILM
- `pkg/sql` (`seeker_sql`): SQL, PPL, EQL
- `pkg/cluster` (`seeker_cluster`): Raft, transport, scatter-gather, snapshots, auth, config
- `pkg/http_api` (`seeker_http`): REST API, engine wiring, `/_ui`
- `pkg/tear_host` (`seeker_tear`): Tear model-checker host
- `apps/bloodseeker` (`seeker_cli`): the `bloodseeker` binary

Also `config/`, `deploy/`, `docs/`. Toolchain pin: `workspace.blood`, `tools/blood.sh`, `Dockerfile`, CI.

## Commands

```sh
./tools/blood.sh check . && ./tools/blood.sh lint .   # fast check
bandage . && bandage lint .                           # supplementary analysis (config: bandage.toml)
./tools/blood.sh pkg fetch
./tools/blood.sh build seeker_cli.main -o build/bloodseeker
./tools/blood.sh build seeker_tear.main -o build/bloodseeker-tear
./check.sh                                            # check, lint, build, proofs
docker build --target prove .
```

Notes: `bandage trace --cut <sym>` shows what a symbol deletion affects, and `bandage lint --fix --dry-run .` previews safe lint autofixes. Workspace rules and package layers live in `bandage.toml`.

## Hard rules

- 0 check and lint findings; never `--no-verify`. No unit test files (`*_tests.blood`).
- `seeker_core` types are a shared contract: change them only with every consumer.
- Security ships off (`security.enabled: false`). Blood crypto/TLS is unaudited: TLS ends at an edge proxy.

## Invariants

- `wal-crash-durability`: acknowledged writes are CRC32C-framed, synced, and replayed; torn tails ignored.
- `merge-search-equivalence`: merging changes no counts, sources, postings, doc values or hits.
- `delete-no-ghosts`: deleted docs never reappear (get, search, count, aggs, k-NN).
- `occ-version-monotonic`: `_seq_no` strictly increases; stale or duplicate-create writes get 409.
- `agg-doc-count-exact`: cross-shard reduction equals single-shard results.
- `knn-filter-sound`: k-NN never returns deleted or filtered docs; scores non-increasing.
- `raft-single-leader-per-term`: one leader per term; committed entries agree.
