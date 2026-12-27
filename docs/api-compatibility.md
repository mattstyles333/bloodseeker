# REST API matrix

Target surface for v1.0. "Compatible" means the request and response shapes of Elasticsearch 8.x / OpenSearch 2.x for the features listed, not every parameter. Nothing here is certified against either project's test suite.

| Area | Endpoints |
|---|---|
| Documents | `/{index}/_doc/{id}`, `_create`, `_update`, `_source`, `_bulk`, `_mget` |
| Search | `_search`, `_msearch`, `_count`, `_explain`, scroll, point in time, `_field_caps` |
| By query | `_reindex`, `_update_by_query`, `_delete_by_query` |
| Indices | create, delete, `_mapping`, `_settings`, `_refresh`, `_flush`, `_forcemerge`, `_analyze`, `_rollover` |
| Templates and aliases | `_index_template`, `_component_template`, `_aliases`, `_data_stream` |
| Ingest | `_ingest/pipeline`, `_simulate` |
| Lifecycle | ILM (`_ilm/policy`), ISM (`_plugins/_ism/policies`) |
| SQL / PPL / EQL | `/_sql`, `/_plugins/_sql`, `/_plugins/_ppl`, `/{index}/_eql/search` |
| Cluster | `_cluster/*`, `_nodes/*`, `_cat/*` |
| Snapshots | `_snapshot/*` (filesystem repository) |
| Operations | `/_prometheus/metrics`, `/_ui` |

Responses carry `X-Elastic-Product: Elasticsearch` for official client libraries. gzip is supported.

Out of scope for v1.0: Java plugins, the Java transport protocol (Bloodseeker nodes cannot join an Elasticsearch or OpenSearch cluster), reading Lucene index files, and full Painless (a subset only).
