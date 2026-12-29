# Bloodseeker

A distributed search, analytics and vector engine with an Elasticsearch 8.x / OpenSearch 2.x style REST API, written from scratch in [Blood](https://github.com/anomalyco/blood) `0.0.25`.

> **Status: young.** `v1.0.0` is tagged and `main` has moved on since. It is not a full drop-in replacement for OpenSearch or Elasticsearch: some routes and options differ or are missing, and Blood itself is young. Keep your source cluster and data until you have checked your own workload. Read [the destructive gaps](docs/api-compatibility.md#destructive-gaps-read-before-writing) and [the limits](docs/api-compatibility.md#known-limits) first.

> **Data loss risk:** a `_delete_by_query` with a missing or misspelt query deletes every document in the target (up to 1,000,000), and `?max_docs=` on the URL is ignored.
>
> **Upgrading:** never run different binary generations on the same data after writes. [Copy the data and rebuild text indices](docs/api-compatibility.md#upgrading-bloodseeker).

Bloodseeker is an independent project. It is not affiliated with or endorsed by Elastic or the OpenSearch project.

## Benchmarks

On a Magento 2.4.9 catalogue workload, median search latency fell **84% versus OpenSearch 2.19.2** and **79% versus Elasticsearch 8.17.4** — to **1.19 ms**, from 7.59 ms and 5.59 ms. Full search reindex took **168.0 s**, versus 445.8 s and 248.4 s.

| Engine | Search median (ms) | Search p95 (ms) | Full reindex (s) |
| --- | ---: | ---: | ---: |
| Bloodseeker | 1.19 | 15.04 | 168.0 |
| OpenSearch 2.19.2 | 7.59 | 35.72 | 445.8 |
| Elasticsearch 8.17.4 | 5.59 | 27.26 | 248.4 |

The search workload is 992 `POST /_search` requests per engine: 811 size-zero requests and 181 hit requests (154 category listing pages of size 12 and 27 of size 101). The 154 listing pages returned identical result order, SQL-loaded IDs, facets and filter groups on all three engines. The reindex is the full Magento `bin/magento indexer:reindex catalogsearch_fulltext` CLI through the final merge. A separate 108-search check matched ordered IDs, totals and facets on all three engines; 31 queries differed on scores above `1e-5`. Single runs on shared x86-64 hardware; no ARM64 or throughput claim, and the test catalogue and benchmark tooling are private. Measured on [`222dab4`](https://github.com/mattstyles333/bloodseeker/commit/222dab409c8db40eba4c2fc0bfc712de267b9186); see [benchmark method, breakdown and limits](docs/benchmarks.md).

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

Needs Linux (x86-64 or ARM64), Blood `0.0.25`, `clang` and `lld`. x86-64 builds target `x86-64-v3` by default; set `BLOOD_CPU=native` to tune for the build machine, or a Clang CPU name such as `neoverse-v2` (Graviton4) when building on Arm. The binary may then not run on older CPUs.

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
