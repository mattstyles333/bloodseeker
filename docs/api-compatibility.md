# REST API compatibility

Checked by reading the source at `e00b765`. Nothing here is certified against the OpenSearch or Elasticsearch test suites. "Supported" means the route exists with the usual request and response shapes, not that every parameter or edge case matches. Unrecognised options are often ignored without an error, so an HTTP 200 is not proof that an option took effect.

## Supported routes

| Area | Endpoints |
|---|---|
| Documents | `/{index}/_doc/{id}`, `_create`, `_update`, `_source`, `_bulk`, `_mget` |
| Search | `_search`, `_msearch`, `_count`, `_explain`, `_validate`, `_field_caps`, `_termvectors`, scroll, `/{index}/_pit` |
| By query | `_reindex` (local only), `_update_by_query`, `_delete_by_query` |
| Indices | create, delete, open, close, `_mapping`, `_settings`, `_refresh`, `_flush`, `_forcemerge`, `_analyze`, `_rollover` |
| Templates and aliases | `_template`, `_index_template`, `_component_template`, `_aliases`, `_data_stream` |
| Ingest | `_ingest/pipeline`, `_simulate` |
| Lifecycle | `_ilm/policy`, `_plugins/_ism/policies` |
| SQL / PPL / EQL | `/_sql`, `/_plugins/_sql`, `/_plugins/_ppl`, `/{index}/_eql/search` |
| Cluster | `_cluster/health`, `state`, `stats`, `settings`, `allocation`; `_nodes`, `_tasks`, `_cat/*` |
| Snapshots | `_snapshot/*`, `fs` repositories under `<path.data>/repos` only |
| Operations | `/_prometheus/metrics`, `/_ui` |

Responses carry `X-Elastic-Product: Elasticsearch` for official client libraries. gzip is supported.

## Known limits

### Silent differences: check these first

- **Point in time does not freeze data.** A PIT remembers which indices it covers. Later writes, updates and deletes become visible to searches that use it after a refresh. Do not rely on it for consistent pagination or export while writing.
- **The OpenSearch PIT open route is not implemented.** `POST /{index}/_search/point_in_time` runs an ordinary search and returns no `pit_id`. `POST /{index}/_pit?keep_alive=1m` opens the handle described above.
- **A scroll holds at most 100,000 hits.** It ends there even if more documents match. Use `_count` for totals.
- **`_reindex` has no remote source.** `source.remote` is ignored, so the request reads an index of that name on the Bloodseeker node. See the migration steps below.
- **`_reindex` and the by-query APIs stop at 1,000,000 documents** unless `max_docs` **in the request body** sets another limit. `?max_docs=` on the URL is ignored, so `_delete_by_query?max_docs=10` deletes every match up to 1,000,000. They run synchronously. `wait_for_completion`, `slices`, `conflicts` and throttling options have no effect.
- **`_reindex` does not carry over routing or versions,** and ignores `dest.routing` and `dest.version_type`.
- **Scripts cannot change the operation.** `ctx.op` is ignored by `_update_by_query` and `_reindex`: `ctx.op = 'delete'` keeps the document and counts it as updated, and `ctx.op = 'noop'` does not stop a write or copy. Use a narrower query or `_delete_by_query` instead.
- **Sliced scroll is not implemented.** `slice` is ignored, so each slice is likely to return every match.
- **`GET /{index}/_search_shards` returns index statistics,** not shard routing.

### Search results and analysis

- Do not assume the same scores, ranking or tokens as OpenSearch. Analyzers, stemming, BM25 statistics and tie order are independent implementations. Compare your own queries, including the order of the first page.
- Scripts support a subset of Painless. There is no `_scripts` API, so stored scripts are not available.
- Analysis files (`stopwords_path`, `mappings_path`, `rules_path`) are not read; use inline lists.
- Plugins cannot be installed. `_nodes` lists `analysis-icu` and `analysis-phonetic` so clients that check for them proceed; that does not mean every option of those plugins exists.
- A result window (`from` + `size`) is limited by `index.max_result_window`, 10,000 by default.

### Operations

- Request bodies are limited to 100 MB by default (`http.max_content_length`).
- No Java transport protocol: Bloodseeker cannot join an OpenSearch cluster, open its data directory or Lucene files, or restore its snapshots.
- Security is off by default, and TLS should end at a proxy. See the [README](../README.md#security-and-tls).
- Upgrading segments from an older Bloodseeker version is one-way. Back up the data directory first.

## Moving from a single OpenSearch node

This is an offline copy through the REST APIs: stop writes, create the indices, copy documents, check, then switch clients. There is no change capture or dual write. Keep OpenSearch untouched until you are satisfied.

### 1. Start Bloodseeker

Follow the [quickstart](../README.md#quickstart-single-node) with a new, empty `path.data`, on a different port or host from OpenSearch. Set `vm.max_map_count` to at least 262144, as for OpenSearch. The examples use:

```sh
export SRC=http://localhost:9200
export DST=http://localhost:9201   # set http.port: 9201 in the Bloodseeker config
```

Add your own authentication options to the `curl` commands if the source needs them. The copy script below sends no credentials, so add an `Authorization` header in its `call` function if either side requires one.

### 2. Recreate the schema

Inventory the source first:

```sh
curl "$SRC/_cat/indices?v&expand_wildcards=all"
curl "$SRC/_alias?pretty"
curl "$SRC/_index_template?pretty"
curl "$SRC/_template?pretty"
curl "$SRC/_component_template?pretty"
curl "$SRC/_ingest/pipeline?pretty"
curl "$SRC/books/_mapping?pretty"
curl "$SRC/books/_settings?pretty"
```

Create each index yourself. Copy the object under `mappings`, and from `settings.index` only what you chose: typically `number_of_shards`, `analysis`, `similarity`, `refresh_interval` and `max_result_window`. Leave out `uuid`, `creation_date`, `version`, `provided_name` and allocation settings. Use `number_of_replicas: 0` on a single node.

```sh
curl -X PUT "$DST/books" -H 'Content-Type: application/json' -d '{
  "settings": {"number_of_shards": 1, "number_of_replicas": 0},
  "mappings": {"properties": {"title": {"type": "text"}, "year": {"type": "integer"}}}}'
curl "$DST/books/_mapping?pretty"
curl "$DST/books/_settings?pretty"
```

An unknown field type is rejected. Other unsupported mapping parameters and settings may be accepted and have no effect. Test each custom analyzer on both servers with the same text:

```sh
curl "$DST/books/_analyze" -H 'Content-Type: application/json' -d '{"field": "title", "text": "Running shoes, size 10"}'
```

Recreate templates, pipelines and ISM policies you need, and review each response. Add aliases after the data check.

### 3. Copy the documents

Stop all writes to the source, then refresh it. Save this as `copy_index.py`. It needs only Python 3, reads with the source's scroll API (so Bloodseeker's scroll limit does not apply) and writes with `_bulk`:

```python
import json, sys, urllib.error, urllib.request

src, dst, index = sys.argv[1:4]

def call(url, body, kind="application/json"):
    request = urllib.request.Request(url, data=body, headers={"Content-Type": kind})
    with urllib.request.urlopen(request) as response:
        return json.load(response)

def check_read(page):
    if page.get("timed_out") or page["_shards"]["failed"]:
        sys.exit("incomplete read from the source")

try:
    urllib.request.urlopen(urllib.request.Request(f"{dst}/{index}", method="HEAD")).close()
except urllib.error.HTTPError as error:
    sys.exit(f"destination index check failed ({error.code}): create the index first")

query = {"size": 500, "sort": ["_doc"], "query": {"match_all": {}}}
page = call(f"{src}/{index}/_search?scroll=5m", json.dumps(query).encode())
check_read(page)
copied = 0
while page["hits"]["hits"]:
    lines = []
    for hit in page["hits"]["hits"]:
        action = {"_index": index, "_id": hit["_id"]}
        if "_routing" in hit:
            action["routing"] = hit["_routing"]
        lines += [json.dumps({"create": action}), json.dumps(hit["_source"])]
    result = call(f"{dst}/_bulk", ("\n".join(lines) + "\n").encode(), "application/x-ndjson")
    if result["errors"]:
        sys.exit(json.dumps([i for i in result["items"] if "error" in i["create"]][:5], indent=2))
    copied += len(page["hits"]["hits"])
    next_page = {"scroll": "5m", "scroll_id": page["_scroll_id"]}
    page = call(f"{src}/_search/scroll", json.dumps(next_page).encode())
    check_read(page)
print(f"{index}: copied {copied}")
```

```sh
curl -X POST "$SRC/books/_refresh"
python3 copy_index.py "$SRC" "$DST" books
curl -X POST "$DST/books/_refresh"
```

It stops at the first failure. To start again, delete the destination index and recreate it. Lower `size` if documents are large.

Limits: the index needs `_source` enabled with no includes or excludes. `_seq_no`, `_primary_term` and `_version` start afresh. Python rewrites the JSON, so source bytes can differ. Very precise decimals can be rounded, and Bloodseeker reads integers outside the signed 64-bit range as floating point. For data streams, parent/child joins or external versioning, use your original ingestion source and test it separately.

### 4. Check before switching

```sh
curl "$SRC/books/_count"
curl "$DST/books/_count"
curl "$DST/books/_search?pretty" -H 'Content-Type: application/json' -d '{"query": {"match": {"title": "dune"}}}'
```

Matching counts are necessary but not sufficient. Also:

- Fetch a sample of ids from both and compare `_source`.
- Replay your application's real queries on both. Compare totals, ids in order, facet buckets and errors.
- Exercise your write paths: create, partial update, delete, bulk failures and optimistic concurrency.
- Restart Bloodseeker and check again.
- Time indexing and search with your own data on the same hardware.

Then recreate aliases, point clients at Bloodseeker and resume writes. To roll back, point them at OpenSearch again; writes made to Bloodseeker after the switch are not there, so keep a way to replay them.
