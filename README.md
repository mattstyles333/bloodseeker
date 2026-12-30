<p align="center">
  <img src="docs/logo.svg" alt="Bloodseeker" width="96" height="96">
</p>

<h1 align="center">Bloodseeker</h1>

<p align="center">
  A distributed search, analytics and vector engine with an Elasticsearch 8.x / OpenSearch 2.x style REST API, written from scratch in <a href="https://github.com/anomalyco/blood">Blood</a> <code>0.0.28</code>.
</p>

**Benchmark (`84c1104`, Blood `0.0.28`):** **27 ms** cold startup, **708 MiB** peak RSS (**4.9× lower** than OpenSearch 2.19.2), **3.6×–4.0×** faster indexing, **1.2×–5.4×** lower search/aggregation p50 latency across the published query patterns, and exact totals across 12/12 catalogue queries with **1.000** BM25 score parity on all 11 matching queries ([full benchmark method, breakdown and limits](docs/benchmarks.md)).

> **Status: young.** `v1.0.0` is tagged and `main` has moved on since. It is not a full drop-in replacement for OpenSearch or Elasticsearch: some routes and options differ or are missing, and Blood itself is young. Keep your source cluster and data until you have checked your own workload. Read [the destructive gaps](docs/api-compatibility.md#destructive-gaps-read-before-writing) and [the limits](docs/api-compatibility.md#known-limits) first.
>
> **Upgrading:** never run different binary generations on the same data after writes. [Copy the data and rebuild text indices](docs/api-compatibility.md#upgrading-bloodseeker).

Bloodseeker is an independent project. It is not affiliated with or endorsed by Elastic or the OpenSearch project.

## Capabilities

In a single ~9.2 MiB native binary:

- Query DSL with Lucene-parity BM25 and graph-aware `match` / `match_phrase` scoring, OpenSearch analyzer defaults and query-time overrides, highlighting, suggesters, and `_termvectors` / `_mtermvectors`.
- Full metric, bucket, nested, and pipeline aggregations with shard-exact reduction and shared filter caching.
- Native HNSW and SQ8 `dense_vector` k-NN search and hybrid RRF ranking.
- Point-in-Time (`_pit` / `_search/point_in_time`), bounded frozen scroll contexts (>100k hits with explicit circuit-breaker bounds), and single-node disabled-refresh (`refresh_interval: -1`) pinned visibility.
- Hardened document and bulk mutations (`_bulk`, `_mget`, `_msearch`, `_update` OCC guards, `_delete_by_query`, `_update_by_query`, `_reindex`, sequential wildcard filtered aliases, and Painless `ctx.op`).
- SQL, PPL, and EQL query engines, ingest pipelines, templates, data streams, ILM/ISM policies, and built-in `/_ui` Dev Console + `/_prometheus/metrics`.
- 3-node Raft clustering, snapshots, 465 proof checks, and 7 Tear model-checked invariants verified on both x86-64 and ARM64 in CI.

## Benchmarks

Matched single-store catalogue benchmark (`84c1104`, Blood `0.0.28`, 12,338 documents / 333,521 indexed incl. nested, 4 CPUs / 8 GiB RAM, 3 GiB JVM heaps):

| Metric | Bloodseeker `84c1104` | OpenSearch `2.19.2` | Elasticsearch `8.17.4` |
| --- | ---: | ---: | ---: |
| Cold startup | **27.4 ms** | 11,042.2 ms | 23,042.9 ms |
| Full indexing | **26.86 s** | 97.94 s | 107.34 s |
| Peak RSS (`VmHWM`) | **708 MiB** | 3,453 MiB | —\* |
| Faceted grid, 2 filters (p50 / p95 ms) | **8.76 / 12.40** | 19.03 / 30.43 | 23.07 / 43.31 |
| Search without aggs (p50 / p95 ms) | **2.84 / 3.37** | 12.79 / 16.26 | 15.47 / 19.68 |
| `_count` (p50 / p95 ms) | **1.52 / 1.81** | 7.23 / 9.30 | 7.03 / 10.15 |
| Unseen nested range (first / repeat p50 ms) | **10.86 / 11.91** | 21.86 / 20.98 | 31.32 / 42.98 |
| Cached repeat (runs 2–5 ms) | **1.36–1.89** | 14.59–15.66 | 21.25–36.36 |
| BM25 score parity (12 queries) | **1.000** (12/12 exact hits) | baseline | — |

\* Launcher wrapper did not expose child JVM peak RSS; both Java engines used `3 GiB` heaps.

- Earlier 28 December 2026 nine-view Magento 2.4.9 run (`222dab4`): full reindex in **168.0 s** (vs 445.8 s OpenSearch / 248.4 s Elasticsearch) and **1.19 ms** median across 992 `POST /_search` requests.
- Single runs on shared x86-64 hardware; see [full benchmark method, breakdown and limits](docs/benchmarks.md).

## Architecture

```
 REST clients
      |
  seeker_http  ── REST API, _ui, metrics
      |
  seeker_cluster ── Raft, routing, scatter-gather, snapshots
      |
  seeker_index ── WAL, segments, merge
      |
  seeker_query · seeker_agg · seeker_vector · seeker_analysis · seeker_ingest · seeker_sql
      |
  seeker_core ── shared types
```

The workspace has 12 packages. See [docs/architecture.md](docs/architecture.md).

## API compatibility

The REST API follows the OpenSearch 2.x / Elasticsearch 8.x shapes for documents, bulk, search, aggregations, aliases, templates, ingest and more. `GET /` reports OpenSearch `2.19.0`. A route being present does not mean every option or edge case behaves the same, and unrecognised options are often ignored rather than rejected.

- [Support matrix and known limits](docs/api-compatibility.md)
- [Upgrading Bloodseeker](docs/api-compatibility.md#upgrading-bloodseeker)
- [Moving from a single OpenSearch node](docs/api-compatibility.md#moving-from-a-single-opensearch-node)

## Quickstart: single node

Needs Linux (x86-64 or ARM64), Blood `0.0.28`, `clang` and `lld`. x86-64 builds target `x86-64-v3` by default; set `BLOOD_CPU=native` to tune for the build machine, or a Clang CPU name such as `neoverse-v2` (Graviton4) when building on Arm. The binary may then not run on older CPUs.

```sh
git clone https://github.com/mattstyles333/bloodseeker && cd bloodseeker
./tools/blood.sh pkg fetch
mkdir -p build
./tools/blood.sh build seeker_cli.main -o build/bloodseeker
sed 's|^path.data: .*|path.data: /tmp/bloodseeker-data|' config/bloodseeker.yml > build/dev.yml
./build/bloodseeker server --config build/dev.yml
curl localhost:9200/_cluster/health
```

Or with Docker:

```sh
docker build -t bloodseeker .
docker run -p 127.0.0.1:9200:9200 -v bloodseeker-data:/var/lib/bloodseeker bloodseeker
```

## Quickstart: 3-node cluster

```sh
docker compose -f deploy/docker-compose.yml up -d --build
curl "localhost:9200/_cat/nodes?v"
```

## Examples

Documents and bulk:

```sh
curl -X PUT localhost:9200/books -H 'Content-Type: application/json' -d '{
  "mappings": {"properties": {
    "title": {"type": "text"}, "year": {"type": "integer"},
    "vec": {"type": "dense_vector", "dims": 3, "similarity": "cosine"}}}}'

curl -X POST 'localhost:9200/_bulk?refresh=true' -H 'Content-Type: application/x-ndjson' --data-binary '{"index":{"_index":"books","_id":"1"}}
{"title":"Dune","year":1965,"vec":[0.9,0.1,0.0]}
{"index":{"_index":"books","_id":"2"}}
{"title":"Emma","year":1815,"vec":[0.0,0.2,0.9]}
'

curl localhost:9200/books/_search -H 'Content-Type: application/json' -d '{
  "query": {"match": {"title": "dune"}},
  "aggs": {"years": {"stats": {"field": "year"}}}}'
```

Vector k-NN:

```sh
curl localhost:9200/books/_search -H 'Content-Type: application/json' -d '{
  "knn": {"field": "vec", "query_vector": [1, 0, 0], "k": 1, "num_candidates": 10}}'
```

SQL, PPL and EQL:

```sh
curl localhost:9200/_sql -H 'Content-Type: application/json' -d '{"query": "SELECT title, year FROM books WHERE year > 1900"}'
curl localhost:9200/_plugins/_ppl -H 'Content-Type: application/json' -d '{"query": "source=books | where year > 1900 | fields title"}'

# EQL reads event data with @timestamp and event.category fields.
curl -X POST 'localhost:9200/logs/_doc?refresh=true' -H 'Content-Type: application/json' -d '{"@timestamp": "2026-01-01T00:00:00Z", "event": {"category": "process"}, "process": {"name": "sh"}}'
curl localhost:9200/logs/_eql/search -H 'Content-Type: application/json' -d '{"query": "process where process.name == \"sh\""}'
```

Ingest pipeline:

```sh
curl -X PUT localhost:9200/_ingest/pipeline/access -H 'Content-Type: application/json' -d '{
  "processors": [{"grok": {"field": "message", "patterns": ["%{IP:client} %{WORD:method} %{URIPATH:path}"]}}]}'
curl -X POST 'localhost:9200/web/_doc?pipeline=access' -H 'Content-Type: application/json' -d '{"message": "10.0.0.1 GET /index.html"}'
```

## Kubernetes

Build and push the runtime image, set it in [deploy/kubernetes/bloodseeker-statefulset.yaml](deploy/kubernetes/bloodseeker-statefulset.yaml) (CI does not publish container images), then:

```sh
kubectl apply -f deploy/kubernetes/bloodseeker-statefulset.yaml
kubectl port-forward svc/bloodseeker 9200:9200
```

## Security and TLS

- **Blood's crypto and TLS libraries are pre-alpha and unaudited.** Do not rely on them to protect traffic. Terminate TLS at an edge proxy such as Caddy or nginx.
- Authentication (Basic / API key) is optional and **off by default** (`security.enabled: false`). Anyone who can reach the port can read, change and delete data.
- Never expose port `9300`, and do not expose `9200` without an authenticating proxy.

The compose file has an optional Caddy profile (TLS plus Basic auth):

```sh
export BLOODSEEKER_DOMAIN=search.example.com
export BLOODSEEKER_PASSWORD_HASH="$(docker run --rm caddy:2 caddy hash-password --plaintext 'change-me')"
docker compose -f deploy/docker-compose.yml --profile tls up -d
```

## Development

```sh
./check.sh                  # check, lint, build, proofs
pre-commit install          # pre-push check and lint
docker build --target prove .
```

See [AGENTS.md](AGENTS.md) for the package map and invariants.

## License

[Apache License 2.0](LICENSE).
