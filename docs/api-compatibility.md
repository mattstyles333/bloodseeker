# REST API compatibility

Checked by reading the source, except the disabled `_source` update refusal for direct and bulk requests, which was compared with OpenSearch 2.19.2 and Elasticsearch 8.17.4. Term vectors, sorting and cursors, the request cache, `profile`, bulk ids and the write gaps (including refresh behaviour) were checked at `c23bc14959e0`; `_mtermvectors` request handling at `eada3c699d7c`; `_source` reads, search output and selectors at `acd3299faab3`; bulk terminal newline at `7fd9272088bb`, update guard refusals at `831efd3841d2`, guarded bulk upserts at `99c488c69785`, destructive `_aliases` guards and peer replay decode refusal at `8cc25581282c`, bulk update field-type and shape preflight at `a3989df9d8d4`, external HTTP bulk media-type preflight and peer replay bulk refusal at `59834483a61c`, standalone missing-delete durable tombstones at `43563ea4fc4f`, direct `_update` pre-effect validation at `faa65348a1bd`, `UpdateRequest` top-level field allowlist and `script.params` preflight at `a6cfd37e7a95`, `_reindex` writer and data stream destination guards at `1a75a7c449e1`, literal `_search` and `_count` target availability (`ignore_unavailable` and `allow_no_indices`) at `ace6ee986e5d`, `_mget` transport, validation, literal targeting, and live version selectors at `8e63fed05355`, sort option preflight, exact numeric and signed-zero sorting, and missing sentinels at `5887f1050bae`, `_msearch` literal target availability, array/non-string `index` handling, and header/URL preflight at `af6e906c797d`, `_update` body OCC guard execution overlay, numeric/string guard parsing, and execution-time string booleans at `06ac7ca77129`, graph-aware `match` / `match_phrase` scoring and query-time `analyzer` overrides at `b6111d02dc96`, analyzer defaults, OpenSearch search precedence, `_analyze` rules, and mapping validation at `ab3e88f8476a`, single-node disabled-refresh (`refresh_interval: -1`) pinned visibility at `030fc1e4cd0c`, frozen scroll contexts and scroll literal target availability at `96eaa05e73db`, BMP emoji tokenization and analysis lifecycle immutability and template validation at `018b2d873eac`, `_delete_by_query`, `_update_by_query`, `_reindex` validation/safety, wildcard filtered aliases, and update script `ctx.op` at `978376b3b6f6`, token categories, `html_strip` end offsets, and suggest-only search semantics at `2a8a1f80600b`, `simple_query_string` operator semantics and flags at `a1c333e1227a`, query-time analyzer validation, `multi_match`/prefix analyzer overrides, sliced scroll, `profile` cache bypass, and closed-index PIT refusal at `9ec40a26b06b`; the rest at `f40279259c10`. Nothing here is certified against the OpenSearch or Elasticsearch test suites. "Supported" means the route exists with the usual request and response shapes, not that every parameter or edge case matches. Unrecognised options are often ignored without an error, so an HTTP 200 is not proof that an option took effect.

## Supported routes

| Area | Endpoints |
|---|---|
| Documents | `/{index}/_doc/{id}`, `_create`, `_update`, `_source`, `_bulk`, `_mget` |
| Search | `_search`, `_msearch`, `_count`, `_explain`, `_validate`, `_field_caps`, `_termvectors`, `_mtermvectors` (`/_mtermvectors`, `/{index}/_mtermvectors`), scroll, point in time (`/{index}/_search/point_in_time`, `/{index}/_pit`) |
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

## Destructive gaps: read before writing

These requests can remove or overwrite data that OpenSearch would have kept. Validate write requests in your application and do not point an untrusted or unchecked client at data you cannot rebuild.

- **Positive `refresh_interval` values do not hide writes, and multi-node clusters do not pin reads.** On single-node servers, open indices with `refresh_interval` `< 0` (such as `-1`) pin searchable reads to the last published snapshot (see [Disabled-refresh visibility](#disabled-refresh-visibility-refresh_interval--1)). Positive intervals (such as `1h`) and multi-node clusters still prepare writes on read, so `_delete_by_query`, `_update_by_query` and `_reindex` can select unrefreshed documents there.

### Replacing documents safely

On an index with `_source` disabled, direct `_update`, bulk `update`, `_update_by_query`, and `_reindex` all refuse requests involving a matched or existing document with a 400 `document_source_missing_exception` before any script, write, or destination index creation runs. Change a document by sending the **complete** document, built from your own source of truth, with `PUT /{index}/_doc/{id}` or a bulk `index` action. Keep the same routing. A response body from Bloodseeker cannot supply the missing fields, although `GET /{index}/_doc/{id}` still returns the document's `_seq_no` and `_primary_term`.

A direct `_update` of an existing document on a disabled-source index is refused with a 400 `document_source_missing_exception`, as in OpenSearch, before any script or write runs. In bulk, when execution reaches the item, `update` fails that item with the same error and other valid items in the same request still run. This includes update scripts, no-op updates and upserts that resolve to an existing document. At execution, a stale effective `if_seq_no` or `if_primary_term` (from metadata or body overlay) is checked before the disabled-source check and returns the usual 409 conflict instead. Neither outcome follows if a whole-request preflight refusal has already refused the batch: in particular, a guarded bulk upsert is refused with a 400 before any item runs (see [Bulk ids and whole-request refusals](#bulk-ids-and-whole-request-refusals)), so no disabled-source item error, 409, or sibling write follows from that request. If a bulk item error is raised through an alias, its `_index` can show the request alias rather than the concrete backing index; match on `_id` and the error type instead. Missing-document upserts, full replacements and deletes are unchanged by the disabled-source refusal itself. Earlier builds accepted these partial updates and rebuilt the document from an empty source, losing fields; if one was used on such an index, replace the affected documents from your original data.

```sh
curl -X PUT 'localhost:9200/archive/_doc/1?refresh=true' -H 'Content-Type: application/json' -d '{
  "title": "Dune", "year": 1965, "status": "reviewed"}'
```

To guard against overwriting a newer write, read the document immediately before replacing it and send that response's `_seq_no` and `_primary_term` as `if_seq_no` and `if_primary_term`, both from the same read. Add `routing` to the read if the document uses it. Do not reuse a pair recorded earlier. A 409 means the document changed: read it again, check that your replacement is still current, then retry. The pair only detects writes made after the read; it does not show that your own data is up to date. If a partial update has already run, replace the affected documents the same way from your original data.

`_source` includes and excludes in the mapping have a related limit: updates and `_reindex` work from a filtered source, so omitted fields can be lost. Replace those documents in full as well, from your own data: do not rely on reading them back from Bloodseeker.

## Known limits

### Silent differences: check these first

- **Scrolls are bounded, not truncated.** Scrolls no longer silently stop at 100,000 hits; instead they fail explicitly with `429 circuit_breaking_exception` above `MAX_FROZEN_SCROLL_ROWS` (`4,000,000`) or `MAX_FROZEN_SCROLL_BYTES` (`512 MiB`). See [Frozen scroll contexts](#frozen-scroll-contexts).
- **`_reindex` has no remote source.** `source.remote` is explicitly refused with `400 illegal_argument_exception` (`remote reindex is not supported`).
- **`_reindex` and the by-query APIs stop at 1,000,000 documents** unless `max_docs` (or body `size` on `_reindex`) sets another limit; `?max_docs=` on the URL is honoured, and `conflicts` (`"abort"` vs `"proceed"`) is honoured (`409` vs `200`). They run synchronously. `wait_for_completion`, `slices`, and throttling URL options have no effect (and unknown body keys such as `source.slice` are rejected with `400 parsing_exception`).
- **`_reindex` does not carry over routing or versions.** `dest.routing` and `dest.version_type` are rejected as unrecognised keys in `dest` (`400 parsing_exception`).
- **Update script `ctx.op` is honoured, with strict name/shape checks.** Painless update scripts in `_update`, `_update_by_query`, and `_reindex` honour `ctx.op` (`"index"`, `"noop"`, `"none"`, `"delete"`, plus `"create"` on `scripted_upsert`), and reject removed/invalid `ctx.op`, removed/non-object `ctx._source`, and unknown variables, methods, or functions with `400 illegal_argument_exception`. See [By-query, `_reindex`, wildcard alias filters, and script `ctx.op`](#by-query-_reindex-wildcard-alias-filters-and-script-ctxop).
- **`GET /{index}/_search_shards` returns index statistics,** not shard routing.
- **Mapping `_source` filters do not cover everything a search returns.** The `_source` of search hits and `top_hits` is filtered as on document reads, but completion suggestions, highlights, `fields`, nested hits and some other outputs can still show excluded values. See [Reading `_source`](#reading-_source).

### Reading `_source`

`GET /{index}/_doc/{id}`, `_source` and `_mget` return the latest write, refreshed or not. Search returns hits through its own path, so the two can differ.

**Mapping settings** (`_source.includes`, `_source.excludes` and `enabled`) apply to `_source` in `_doc`, `_source`, `_mget`, ordinary search hits (including `_msearch`, point in time and collapse `inner_hits`) and root-document `top_hits`:

- Includes and excludes reach into objects inside arrays, and a literal dotted key such as `"a.b"` counts as below `a`.
- With `_source` disabled, `_doc`, `_mget`, search hits and root-document `top_hits` have no `_source` key. `GET` and `HEAD /{index}/_source/{id}` return 404.
- A missing `_source` is not the same as `"_source": {}`, which is what an empty document, or a filter that leaves no fields, returns. Client code should allow for both.

**A mapping update cannot change them.** `PUT _mapping` may leave `_source` out, which keeps the current settings. If it supplies `_source`, the values after defaults (`enabled: true`, empty lists) must equal the current ones, lists in the same order, or the whole request is a 400 and no target changes. This also applies to an index created without mappings, so set `_source` when creating the index or in its template. In a mapping update, `_source` must be an object holding only `enabled` (`true` or `false`, as a boolean or string) and `includes` and `excludes` (arrays of strings); anything else is a 400 `mapper_parsing_exception`.

**Other search output is not filtered this way.** Do not rely on a mapping exclude to keep a value out of search responses:

- Highlights, `fields`, fields named in `stored_fields`, `script_fields`, nested `inner_hits` and `top_hits` of nested objects read the source under weaker rules. They can show excluded fields inside arrays or under literal dotted keys, and can miss included fields inside arrays.
- The `_source` of completion suggestions follows the same weaker rules, and is `{}` rather than missing when `_source` is disabled. The suggester takes its own `_source` option; the search's selector does not apply to it.
- With `_source` disabled, do not expect highlights, `fields` values or nested `inner_hits` that depend on the source.
- SQL, PPL and EQL also use the weaker rules, and a disabled source is empty to them (EQL events show `"_source": {}`).
- `docvalue_fields`, sort values and aggregations can return indexed values of excluded fields.

**Request filters** (`_source`, `_source_includes`, `_source_excludes`) apply on top of the mapping filter, on `_doc`, `_source`, `_mget`, `_search` and `_msearch`, including point in time. A literal dotted key counts as below its prefix.

- On the URL, any of the three replaces the body's `_source` as a whole; they are not merged. On `_msearch`, URL parameters apply to every search.
- `_mget` is the other way round: a `_source` on an individual `docs` entry wins over the URL.
- `_source=false` turns the source off whatever the other two say, and is a 400 on the `_source` endpoint. `_source_includes` replaces a path list given in `_source`.
- The singular `_source_include` and `_source_exclude` are a 400.
- Request filters select what appears in `_source`. They do not filter highlights, `fields` or the other outputs listed above.
- `top_hits` takes its own `_source` option; the search's selector and URL parameters do not apply to it. In that option use `false`, a pattern, a list, or `includes` / `excludes`. The singular keys `include` and `exclude` are ignored there, so they narrow nothing.
- A search with a non-empty `stored_fields` that does not list `_source` returns its main hits without it.

**Stored bytes are not necessarily the bytes you sent.** Single-document writes and updates rewrite the JSON, while a bulk source line can be stored as written. Filtered reads rewrite it too, as do `top_hits`. An ordinary search with no mapping or request filtering may pass the stored bytes through, but do not depend on it. Compare `_source` as parsed JSON, not byte for byte.

### Point in time

`POST /{index}/_search/point_in_time?keep_alive=1m` (OpenSearch) and `POST /{index}/_pit?keep_alive=1m` (Elasticsearch) freeze the documents visible when opened. Later writes, updates, deletes and refreshes do not change what searches on that id return.

```sh
curl -X PUT localhost:9200/editions -H 'Content-Type: application/json' -d '{
  "mappings": {"properties": {"isbn": {"type": "keyword"}, "year": {"type": "integer"}}}}'
curl -X POST 'localhost:9200/editions/_doc?refresh=true' -H 'Content-Type: application/json' -d '{"isbn": "a1", "year": 1965}'
curl -X POST 'localhost:9200/editions/_search/point_in_time?keep_alive=1m'

# Use the returned pit_id. No index in the search path.
curl localhost:9200/_search -H 'Content-Type: application/json' -d '{
  "pit": {"id": "PIT_ID", "keep_alive": "1m"},
  "size": 100, "sort": [{"year": "asc"}, {"isbn": "asc"}]}'
# Next page: the same request plus "search_after": the last hit's "sort" array.

curl localhost:9200/_search/point_in_time/_all
curl -X DELETE localhost:9200/_search/point_in_time -H 'Content-Type: application/json' -d '{"pit_id": ["PIT_ID"]}'
```

- A point in time lives on the node that opened it and is lost on restart. Send every request for it to that node.
- `keep_alive` is required to open, at most 24h, and a shorter renewal does not shorten it. A node holds at most 300.
- Deleting or closing one of its indices ends it. Open contexts keep old data in memory, so close them.
- Opening a PIT (`pit.blood`) parses `ignore_unavailable` (default `false`), refuses explicitly named closed indices with `400 index_closed_exception` before preparing any live sibling, skips closed indices on wildcards (`/*`, `pattern*`, and exclusions; leading `/_all` PIT paths remain rejected by `path_shape.blood`), and fails with `400 illegal_argument_exception` (`no open indices for point in time`) when all matched target indices are closed.
- A search with `pit` cannot name an index or use `routing` or scroll. `_count` and by-query requests do not accept `pit`.
- `from` + `size` is still limited by `index.max_result_window`. Page with `search_after` and end the sort with a unique field: `_shard_doc` does not break ties across shards.
- A missing or expired id is a 404 `search_context_missing_exception`; OpenSearch wraps it in `search_phase_execution_exception`.

### Frozen scroll contexts

- **Scope and snapshot capture (`frozen_scroll.blood`, `frozen_lifetime.blood`, `pit.blood`).** `POST`/`GET` `/{index}/_search?scroll=...` (and `/_search?scroll=...`), `POST /_search/scroll`, and `DELETE /_search/scroll` (plus `/_search/scroll/{id}` and `/_search/scroll/_all`) run on the exclusive engine gate against frozen `PublishedIndex` snapshots (reusing held pins for open single-node `refresh_interval: -1` indices or matching open-PIT snapshots with identical name, UUID, generation, schema, and shard stamps, or capturing a fresh clean published snapshot).
- **Incremental pagination and two projection paths (`frozen_order.blood`, `frozen_rank.blood`, `frozen_page.blood`, `frozen_eligible.blood`, `frozen_admission.blood`).** Compact `(slot, doc, score)` rank tuples (plus sparse named-query matches keyed by global rank) eliminate the old 100,000-hit truncation cap. Eligible single-index `_source: false` direct-numeric / `_doc` scrolls (`frozen_eligible` + `frozen_published_field_proven`, when all shards succeed) use metadata-only `fetch_scroll_meta` without decompressing `_source`. All other scroll shapes use `fetch_scroll` with each member's open-time effective merged mapping. Aggregations and `suggest` are computed and returned on page 1 only.
- **Bounded limits and `429` refusals.** `MAX_FROZEN_SCROLLS = 500` (shared across legacy and frozen scroll stores; expired contexts in both stores are swept first, then `429 too_many_scroll_contexts_exception`), `MAX_FROZEN_PAGE_SIZE = 10000` (with per-index `index.max_result_window` checked first via `400 search_phase_execution_exception`), `MAX_FROZEN_SCROLL_ROWS = 4,000,000` (`429 circuit_breaking_exception`, never truncating), `MAX_FROZEN_SCROLL_BYTES = 512 MiB` (`536870912`, conservative charged-state cap covering context/target/member/row/named-match overhead, returning `429 circuit_breaking_exception`), and keep-alive `1ms..24h` (`400` outside that range, validated before context admission and snapshot capture).
- **Snapshot isolation and member retirement.** Later writes, updates, deletes, refreshes, force merges, and alias retargeting do not affect open scroll pages. `_close`, `DELETE /{index}`, `_aliases` `remove_index`, and snapshot `_restore` permanently mark matching members lost and release their frozen snapshot handles immediately. When all members are lost (including any single-index scroll), the context retires immediately (`404 search_phase_execution_exception` wrapping `search_context_missing_exception` on continuation; `404` with `num_freed: 0` on clear). When other members survive, subsequent pages skip lost rows without counting them toward page `size`, report surviving `hits.total.value` and `max_score`, report `_shards` (`total`, `successful`, `failed`, `skipped: 0`) with `search_context_missing_exception` entries in `failures`, and `DELETE /_search/scroll` returns `num_freed` equal to the surviving shards.
- **Caveats and refusals.** Opening rejects `from > 0`, `size: 0`, disabling `track_total_hits` (accepted scrolls force exact totals), nonempty `rescore`, `collapse`, `search_after`, and `pit` + `scroll` (`400`). On empty scrolls (`targets.is_empty()`), `scroll_open_request` validation and `collapse`/`search_after` refusals still run (when `req.rank` is absent). Scroll IDs are opaque 64 lowercase hex strings: any valid 64-hex unknown, expired, or retired ID returns `404` rather than OpenSearch's base64 EOF `400`, while malformed IDs return `400` (`Cannot parse scroll id`).
- **Sliced scroll (`search_types.blood`, `query/src/search.blood`, `scroll_open.blood`, `frozen_eligible.blood`).** `slice: {id, max, field?}` requires `id >= 0`, `2 <= max <= 2147483647`, and `id < max` (unknown keys, empty string or non-string non-null `field`, and bad types fail with `400 x_content_parse_exception`; omitted or `null` `field` uses default `xxh64(_id)` slicing). It requires `scroll` or `pit` and is rejected with `400 illegal_argument_exception` on plain `_search` and `_count`. Matched documents are partitioned deterministically via `xxh64(_id) % max == id` (default) or Euclidean modulo on a numeric/date `doc_values` `field` (`long`, `integer`, `short`, `byte`, `date`; non-numeric or `doc_values: false` fields fail with `400 illegal_argument_exception`). Sliced scrolls disable metadata-only `fetch_scroll_meta`.

### Sorting and paging

- Sorting on an unmapped field is a 400 unless `unmapped_type` names a real type (or, for a geo distance sort, `ignore_unmapped` is set). Across several indices, one index without the field fails the whole request.
- `search_after` needs a sort with the same number of values and is rejected in a scroll. `from` is still accepted with it.
- Sorting on a `text` field needs `fielddata: true`. A mapping written by an older binary may not record the flag, and then the sort is accepted.
- A sort on `_score` alone, descending, is ordinary relevance order: hits have no `sort` array unless the request has `search_after`. With other sorts, `max_score` is `null` unless `track_scores` is set.
- `search_after` returns only hits strictly after the cursor, so hits tied with it on every sort key are skipped. End the sort with a field that is unique across everything searched. Date sort values are epoch milliseconds. Score and numeric field cursors accept numbers or numeric strings (`1.5` or `"1.5"`); other text is a 400.
- To page by score, sort on a tiebreaker from the first request, so that each hit carries both cursor values:

```sh
curl localhost:9200/editions/_search -H 'Content-Type: application/json' -d '{
  "size": 10, "sort": [{"_score": "desc"}, {"isbn": "asc"}],
  "query": {"match_all": {}}}'
# Next page: add "search_after": the last hit's "sort" array, unchanged.
```

A score cursor is only as stable as the scores: writes and refreshes between pages can move hits. Use a point in time when that matters.

### Term vectors

Text fields keep the `term_vector` mapping parameter; other field types ignore it.

```sh
curl -X PUT localhost:9200/notes -H 'Content-Type: application/json' -d '{
  "mappings": {"properties": {"body": {"type": "text", "term_vector": "with_positions_offsets"}}}}'
curl -X PUT 'localhost:9200/notes/_doc/1?refresh=true' -H 'Content-Type: application/json' -d '{"body": "red kite"}'
curl localhost:9200/notes/_termvectors/1
curl 'localhost:9200/notes/_mtermvectors?ids=1,2&fields=body'
```

- Without `fields`, a stored document lists only fields with a mode other than `no`. A named or `*` pattern field without one is returned if `_source` holds its value; a text field is then analyzed again, without `copy_to` values.
- For a field with a mode, positions and offsets are returned only if the mode includes them (`yes` returns term frequencies and no tokens). `positions=false` and `offsets=false` narrow further. Payloads are accepted in the mode name but never returned.
- Offsets count UTF-8 bytes, not UTF-16 characters as OpenSearch does.
- Statistics for a stored document come from its shard only. `term_statistics` is off by default, `field_statistics` on.
- `_termvectors` takes the stored id from the URL; an `_id` in its body is ignored. Send an unindexed `doc` to `/{index}/_termvectors` to analyze it instead.
- `_mtermvectors` handles `docs` first, then each distinct id from the `ids` URL parameter (comma-separated) and the body `ids`. The last `ids` URL parameter wins, and spaces are removed from its ids.
- In `_mtermvectors`, each item needs one index name or an alias of one index. A missing index, pattern or list gives an error on that item, as does an empty id. The whole request is a 400 if an item has no index at all, an alias covers several indices, or the body is malformed (for example an unknown field in `docs` or `parameters`, or an entry with neither `_id` nor `doc` and no shared one in `parameters`). Unknown top-level body keys are not rejected, so check the response items as well as the status. Some errors raised while reading an item, such as a closed index, still fail the whole request.
- **Existing indices:** one created by a binary that did not keep `term_vector` behaves as `no`, and a mapping update cannot change the mode. Create a new index with the mode and reindex into it.
- A mapping update that restates such a field must repeat its mode; leaving it out means `no` and is refused.

### Request cache and `profile`

- `_search` replies are cached, apart from scroll, point in time, `profile: true`, `size` over 1,000, and requests containing text such as `now`, `random_score`, `script_score` or `function_score`. A cached reply reports the current request's `took`.
- Skip the cache with `?request_cache=false`, or set `index.requests.cache.enable` to `false`.
- `profile: true` (including `"true"` string and `\u`-escaped `"profile"` keys via `is_profile_true`) bypasses request cache lookups, writes, and miss counters across all read paths (`cache.blood`, `readonly.blood`, `viewread.blood`), while `"profile": false` remains cacheable. `SearchResponse.profile` itself is still not populated.

### Bulk ids and whole-request refusals

#### External HTTP bulk media-type preflight

On external HTTP requests (`POST` or `PUT` `/_bulk` or `/{index}/_bulk` with exact 1 or 2 segments, where `{index}` does not start with `_`) carrying a non-empty unpacked entity, Bloodseeker validates `Content-Type` (and paired Elasticsearch `Accept` when required) before bulk body preflight. Zero-byte raw bodies and gzip bodies that decompress to 0 bytes bypass this media-type check and reach bulk body validation (HTTP 400 `request body is required`). Embedded `BloodseekerEngine.dispatch`, `route`, and `bulk` calls are unaffected.

- **Precedence.** On the HTTP server path, framing, gzip decompression, the `max_body` 413 check, and initial path-shape validation (`check_shape`) run first (before checking whether a view exists, so an unauthenticated wrong-method request like `GET /_bulk` returns 405 before authorization). On security-enabled / non-view engine paths, authorization (`e.sec.check`) runs before the engine's shape check and before media-type validation. Media-type validation always runs before bulk body preflight (`check_bulk`), cell checkout, index auto-create, writes, and state publication. On the view-backed server path, a refusal increments `request_total` once and returns directly before acquiring the writer gate (without setting `pre_effect_refused`); on the engine path, a refusal sets `pre_effect_refused = true` to suppress publication (also counting once in `request_total`). Neither path publishes.
- **Accepted `Content-Type` values** (case-insensitive media type, optional whitespace ` ` / `\t` trimmed, ordinary parameters allowed):
  - `application/json` and `application/x-ndjson` (no `Accept` pairing required).
  - `application/vnd.opensearch+json` and `application/vnd.opensearch+x-ndjson` (no `Accept` pairing required).
  - `application/vnd.elasticsearch+json` and `application/vnd.elasticsearch+x-ndjson` **only** when paired with exactly one `Accept` header whose media type is `application/vnd.elasticsearch+json` and whose `compatible-with` parameter matches (`7` on both, `8` on both, or absent on both). Empty parameter segments are ignored; non-empty parameter segments without `=` before `"` are rejected; `compatible-with` must appear at most once per header with unquoted value `7` or `8` and no whitespace around `=` (other parameters' values are not validated beyond quote-aware header scanning).
- **Refusals** (all `illegal_argument_exception`):
  - **HTTP 406 (`Not Acceptable`):** missing `Content-Type`, or unsupported media types (for example `text/plain`, `application/octet-stream`, `application/xml`, `application/cbor`, `application/yaml`, `application/vnd.elasticsearch+smile`).
  - **HTTP 400 (`Bad Request`):** duplicate `Content-Type` headers, empty `Content-Type`, unquoted `,` list separators anywhere in `Content-Type` or a paired Elasticsearch `Accept`, unclosed quotes or dangling backslash escapes, empty or quote-containing media types, `application/smile`, or missing/duplicate/incompatible/malformed Elasticsearch `Accept` or `compatible-with` parameters.
- **Caveats.** Quote-aware scanning allows commas and semicolons inside valid quoted parameter values. This preflight adds no response `Content-Type` negotiation, binary codecs (Smile/CBOR), or new `Content-Encoding` rules. Non-bulk endpoints do not run this media-type preflight.

`_bulk` is checked before any item runs: every action line is parsed and validated first. Some problems refuse the **whole request** with a 400 — no `items` array, nothing in that request is written, earlier valid items do not run, and that request does not create a missing index. Others fail only their item (an HTTP 200 reply with `errors: true`), and valid siblings still run when execution reaches them. Do not assume a malformed request is safe in general: only the preflight refusals below have the nothing-written guarantee.

Whole-request 400 refusals:

- **The body must end with a newline.** After decoding, the last byte must be a line feed (`\n`), even when the final source line is complete JSON. Without it the request is refused with `The bulk request must be terminated by a newline [\n]`. A CRLF ending satisfies this (its last byte is a line feed), and extra blank lines at the end are fine. An empty or whitespace-only body is refused earlier with `request body is required`, and a body that is not valid UTF-8 is refused before that.
- **Long ids.** An `_id` longer than 512 bytes (not characters) on an `index`, `create` or `update` action refuses the whole request with `_id is too long, must be no longer than 512 bytes`. `delete` actions are not covered by this check.
- **Retried compare-and-write updates.** An `update` action whose effective guard pair carries **both** `if_seq_no` and `if_primary_term` (from action metadata, top-level body fields, or one half in each after body overlay), together with a positive `retry_on_conflict` (a JSON integer or a decimal string, such as `3` or `"3"`), refuses the whole request with HTTP 400 `action_request_validation_exception` (`compare and write operations can not be retried`) in the aggregated validation pass below. A `retry_on_conflict` of `0` does not trigger this. Guard parameters on the `_bulk` URL are still refused separately, and earlier guard, URL, or long-id errors still fail before source scanning and aggregated validation.

```sh
printf '%s\n' \
  '{"update": {"_index": "editions", "_id": "1", "if_seq_no": 3, "if_primary_term": 1, "retry_on_conflict": 2}}' \
  '{"doc": {"status": "reviewed"}}' |
  curl -X POST localhost:9200/_bulk --data-binary @- -H 'Content-Type: application/x-ndjson'
# The refusal above is a whole-request 400: drop the final newline and the
# terminal-newline rule refuses the request the same way.
```

Execution-time failures leave valid siblings running. Earlier checks for `update` actions run in preflight — the source structure and field-type check on the physical source line, and the aggregated update validation below, which also reads action metadata:

- **Blank, incomplete or malformed immediate `update` source refuses the whole batch.** Before any item runs, the physical line immediately after each `update` action line must be a complete JSON object with no repeated key at any nesting level. A blank line (only spaces, tabs or a CR), a non-object or incomplete first value, malformed JSON inside that first object, or a duplicate key anywhere inside it returns a whole-request 400 with no `items` array; earlier valid items in that request do not run. Keys are compared after decoding, so `"doc"` and `"\u0064oc"` are the same key. Known limit: an isolated-surrogate escape such as `"\ud800"` decodes lossily to U+FFFD, so it collides with a literal `�` key in the same object and counts as a duplicate.
- **Top-level field allowlist and type preflight inside the first `update` object.** The shared update-body scanner (`check_bulk_update_source` for bulk `update`, `check_direct_update_body` for non-replay direct `POST /{index}/_update/{id}`) enforces the 9-field top-level (`depth == 0`) `UpdateRequest` allowlist: `doc`, `script`, `upsert`, `doc_as_upsert`, `detect_noop`, `scripted_upsert`, `_source`, `if_seq_no`, `if_primary_term`. Keys at `depth > 0` (document, `upsert`, `_source`, or `script.params` content) are never subject to the top-level allowlist:
  - Any other top-level key fails preflight with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] unknown field [<name>]`).
  - `doc` and `upsert` must be JSON objects. Any other JSON type fails with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] <field> doesn't support values of type: <token>`, where `<token>` is `VALUE_NULL`, `VALUE_BOOLEAN`, `VALUE_NUMBER`, `VALUE_STRING`, or `START_ARRAY`).
  - `doc_as_upsert`, `detect_noop`, and `scripted_upsert` must be JSON booleans or exact lowercase `"true"` / `"false"` strings. Any non-boolean, non-string type fails with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] <field> doesn't support values of type: <token>`), and any other string fails with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] failed to parse field [<field>]`).
  - `if_seq_no` and `if_primary_term` at depth 0 accept JSON integers (`0..=i64::MAX`), finite JSON floats/exponents in `(-2^63, 2^63)` truncated toward zero (for example `0.0`, `0.5`, and `-0.5` parse as `0`; `10.5` as `10`; `1e2` as `100`), and strict Java `Long.parseLong`-style decimal integer strings with an optional single leading `+` (for example `"0"`, `"10"`, `"+10"`). Negative values after truncation (such as `-1`, `-1.5`, `"-1"`), overflow (`9223372036854775808`, `1e20`, `1e400`), and non-integer strings (`"x"`, `"0.5"`) fail with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] failed to parse field [<name>]`); other JSON types (`null`, bool, array, object) fail with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] <name> doesn't support values of type: <token>`). Zero `if_primary_term` (`0`, `0.0`, `0.5`, `"0"`) parses as `0` and fails post-overlay validation with HTTP 400 `action_request_validation_exception`.
  - `script` must be a JSON string or object; any other JSON token type fails with HTTP 400 `x_content_parse_exception` (`[UpdateRequest] script doesn't support values of type: <token>`) and leaves `has_script` false. Directly inside a top-level `script` object (`depth == 1` only; nested `"params"` inside `script.params` or elsewhere is not re-checked), `params` must be a JSON object or `null` — booleans, numbers, strings, and arrays fail with HTTP 400 `x_content_parse_exception` (`[script] params doesn't support values of type: <token>`). Accepting `script.params: null` is a retained compatibility exception (upstream OpenSearch/Elasticsearch parsers require an object and reject `null`). Other fields inside `script` (`source`, `id`, `lang`, `options`, etc.) remain unchecked at preflight and reach execution/item handling.
  - `_source` remains value-unrestricted at preflight (still scanned for JSON syntax and duplicate keys).
  - **Precedence:** unknown top-level keys, invalid `script` types, invalid `script.params` types, invalid `if_seq_no`/`if_primary_term` values, invalid `scripted_upsert`/`doc_as_upsert`/`detect_noop` values, and other top-level field-type errors are recorded into the deferred first-error `type_err` slot (`record_type_err`) while scanning continues. As a result, duplicate keys (`json_parse_exception` at top level, `x_content_parse_exception` deeper) and malformed JSON or EOF (`json_e_o_f_exception` on unexpected EOF, `json_parse_exception` in the outermost object, `x_content_parse_exception` deeper) take precedence over `type_err`, and `type_err` takes precedence over aggregated `action_request_validation_exception`. Bulk still stops at the closing `}` of the first object and reports any retained `type_err` in action order before aggregated validation runs.
- **Trailing content is not covered by that check.** Anything after the first complete object on the immediate source line — a second value or other trailing garbage — is left to the execution parser, which may fail only that item where the references accept the first object alone. Do not rely on trailing content being ignored, or on it refusing the whole batch.
- **Bulk action line duplicate keys and `update` metadata guards (`check_action_shape`, `set_update_meta_guards`).** Duplicate decoded keys in bulk action or metadata lines fail with HTTP 400 `json_parse_exception` (`Duplicate field '<name>'`); non-duplicate malformed action lines remain HTTP 400 `illegal_argument_exception` (`Malformed action/metadata line [<mark>]`). For `update` action metadata, `if_seq_no` and `if_primary_term` accept JSON integers, finite floats truncated toward zero, and strict decimal integer strings with an optional single leading `+`; negative, overflow, or invalid values fail with HTTP 400 `illegal_argument_exception`. Pair-completeness and `if_primary_term == 0` are deferred until after body overlay.
- Other execution failures — a bad source line found at execution time, a 409 conflict, a missing document on an `update`, or a mapping error — fail only their item. An action line that is not a valid action, or has unusable versioning parameters, still rejects the whole request.
- `create` on an existing id fails that item with a 409; `index` replaces the document.
- `index` or `create` without an `_id` generates one; `update` and `delete` require it.

- **Overlay and aggregated bulk `update` validation (`apply_update_body_guards`).** After every structural/action error, per-action argument error (such as a long id or refused URL guard parameters), and source parse, duplicate-key, and field-type check passes for every action, Bloodseeker overlays parsed top-level body `if_seq_no` and `if_primary_term` onto each `update` action's metadata `WriteArgs` (body wins per field; halves combine across metadata and body), then gathers validation refusals in action order and rejects the whole request with HTTP 400 `action_request_validation_exception` and no `items` array. On refusal, zero writes occur, no sibling item runs, no missing index is created, and nothing is published (including across peer replay). *Guarded* means the effective `WriteArgs` after overlay carries both `if_seq_no` and `if_primary_term`. For each `update` action, applicable messages are emitted in this order:
  1. `if_seq_no and if_primary_term must be set together, with a positive primary term` (when only one of the effective guards is set or effective `if_primary_term == 0`);
  2. `compare and write operations can not be retried` (when guarded and `retry_on_conflict` is positive);
  3. `an id must be provided for compare and write operations` (when guarded and `_id` is empty);
  4. `compare and write operations can not be used with upsert` (when guarded and top-level `doc_as_upsert` is `true` or `"true"`), then ``upsert requests don't support `if_seq_no` and `if_primary_term` `` (when guarded and top-level `upsert` is an object);
  5. `script or doc is missing` (when neither top-level `doc` nor top-level `script` is present);
  6. `can't provide both script and doc` (when both top-level `doc` and top-level `script` are present);
  7. `doc must be specified if doc_as_upsert is enabled` (when top-level `doc_as_upsert` is `true` or `"true"` without top-level `doc`).
  Messages are formatted as `Validation Failed: 1: <msg1>;2: <msg2>;...` (only the messages that apply). The check consults neither document existence nor the target index's `_source` setting, so it takes precedence over the execution-time outcomes it pre-empts — a disabled-source item error, a stale-guard 409, a missing-document/create-path item error, and sibling writes alike. When preflight passes, the overlaid effective `if_seq_no` and `if_primary_term` are enforced at execution time (`409 version_conflict_engine_exception` on conflict, `404 document_missing_exception` on missing document or tombstone, `200` on match).
- **Execution-time boolean strings and defensive check.** `update_document` evaluates exact `"true"` / `"false"` strings alongside JSON booleans for `detect_noop` (default `true`), `doc_as_upsert` (default `false`), and `scripted_upsert` (default `false`). `WriteArgs.check` also defensively enforces pair-completeness and a positive primary term for all callers of `update_document`.
- **Limits of bulk `update` preflight.** It applies to bulk `update` only; direct `POST /{index}/_update/{id}` has its own pre-effect validation (see [Direct `_update` pre-effect validation](#direct-_update-pre-effect-validation)). Outside the top-level allowlist, guard parsing, boolean string checks (`doc_as_upsert`, `detect_noop`, `scripted_upsert`), `script` type check, and direct `script.params` check above, script grammar and other fields inside `script` (`source`, `id`, `lang`, `options`, etc.) and `_source` remain unvalidated at preflight and still reach execution or item-level errors. `if_seq_no`, `if_primary_term`, `upsert`, `doc_as_upsert`, `detect_noop`, `scripted_upsert`, `doc`, or `script` appearing only nested inside `doc`, `upsert`, or another value, `doc_as_upsert` of `false` or `"false"`, `scripted_upsert` on its own, or keys in trailing content after the first complete body object do not trigger guarded-upsert refusals.
- **Item failures can still create a missing index.** Once a request passes preflight (including the bulk update preflight checks above), an `update` naming a missing index (with no upsert) creates that empty index and then fails its item as missing; earlier items have already run. The nothing-written guarantee above covers only the preflight refusals, not execution-time failures.

### Direct `_update` pre-effect validation

Non-replay direct `POST /{index}/_update/{id}` requests (`!replay_doc`, after path-shape and security-enabled authorization checks) run a pre-effect validation pass **before** `update_document`, alias checks, or index auto-creation (`write_index`).

Exact validation order:

1. **URL write-argument and guard checks (`WriteArgs.from_update_query`, `a.check_update_pre_body()`).**
   - `if_seq_no` and `if_primary_term` use last-occurrence-wins semantics, require strict decimal integer strings (optional single leading `+`, no floats), fail negative or unparseable values with HTTP 400 `illegal_argument_exception`, and defer pair-completeness and `if_primary_term == 0` until after body overlay.
   - `op_type`, `version`, `version_type`, `_version`, `_version_type`, and `require_alias` still validate pre-body (HTTP 400 `action_request_validation_exception` or `illegal_argument_exception`).
   - Non-update routes (`_doc`, `_create`, `DELETE`, and peer replay) retain `WriteArgs.from_query`.
2. **Long `_id`.** An `_id` longer than 512 bytes fails with HTTP 400 `action_request_validation_exception` (`_id is too long, must be no longer than 512 bytes`).
3. **Direct body scan (`check_direct_update_body`).**
   - Strict UTF-8 (`400 illegal_argument_exception`).
   - Non-blank JSON object (`400 x_content_parse_exception`: `[1:0] [UpdateRequest] Expected START_OBJECT but was: null` when blank, or `Expected START_OBJECT but was: <token>` when non-object).
   - Duplicate decoded keys (`400 json_parse_exception` at depth 0, `400 x_content_parse_exception` deeper) and JSON syntax/EOF errors (`json_parse_exception` in the outermost object, `x_content_parse_exception` deeper, `json_e_o_f_exception` on unexpected EOF).
   - Trailing content after the first object (`400 parsing_exception`, `invalid JSON: trailing content after value`). Unlike bulk `update`, which stops at the end of the first object, direct `_update` checks trailing content **before** reporting any retained `type_err`.
   - Shared `UpdateRequest` allowlist and field-type checks (same scanner and rules as bulk `update` above): top-level keys (`depth == 0`) are restricted to `doc`, `script`, `upsert`, `doc_as_upsert`, `detect_noop`, `scripted_upsert`, `_source`, `if_seq_no`, `if_primary_term`; unknown top-level keys fail with `400 x_content_parse_exception` (`[UpdateRequest] unknown field [<name>]`); `doc` and `upsert` must be objects; `doc_as_upsert`, `detect_noop`, and `scripted_upsert` must be booleans or exact `"true"` / `"false"` strings; `if_seq_no` and `if_primary_term` accept JSON integers (`0..=i64::MAX`), finite JSON floats/exponents in `(-2^63, 2^63)` truncated toward zero, and strict `Long.parseLong`-style decimal integer strings with an optional single leading `+` (negative after truncation, overflow, non-integer strings, and other types fail with `400 x_content_parse_exception`; zero `if_primary_term` parses as `0` and fails post-overlay validation with `400 action_request_validation_exception`); `script` must be a string or object (otherwise `has_script` stays false); direct `script.params` (`depth == 1` only) must be an object or `null` (retained compatibility exception vs upstream parsers, which reject `null`). `_source` and other `script` fields remain unrestricted at preflight. Deferred `type_err` (via `record_type_err`) loses to duplicate keys, malformed JSON/EOF, and trailing content (`parsing_exception`), and wins over aggregated `action_request_validation_exception`.
4. **Full JSON parse (`parse_body`).**
5. **Overlay and aggregated update validation (`apply_update_body_guards`, `400 action_request_validation_exception`).** Body `if_seq_no` and `if_primary_term` override URL values per field (halves combine across URL and body) before validating the effective guard pair. Every `retry_on_conflict` query occurrence is also checked post-overlay against an effective compare-and-write pair: if any occurrence parses as a positive `i64` (`> 0`), the request fails with `compare and write operations can not be retried` (`0`, negative, non-integer, overflowing-`i64`, or absent values proceed). Applicable messages are emitted in this order as `Validation Failed: 1: <msg1>;2: <msg2>;...`:
   1. `if_seq_no and if_primary_term must be set together, with a positive primary term` (only one effective guard set or effective `if_primary_term == 0`);
   2. `compare and write operations can not be retried` (effective pair complete and `retry_on_conflict > 0`);
   3. `an id must be provided for compare and write operations` (effective pair complete and `_id` is empty);
   4. `compare and write operations can not be used with upsert` (guarded and top-level `doc_as_upsert` is `true` or `"true"`);
   5. ``upsert requests don't support `if_seq_no` and `if_primary_term` `` (guarded and top-level `upsert` is an object);
   6. `script or doc is missing` (neither top-level `doc` nor top-level `script` is present);
   7. `can't provide both script and doc` (both top-level `doc` and top-level `script` are present);
   8. `doc must be specified if doc_as_upsert is enabled` (top-level `doc_as_upsert` is `true` or `"true"` without top-level `doc`).
6. **Execution (`update_document`).** `WriteArgs.check("update")` defensively enforces pair-completeness and a positive primary term for all callers of `update_document`. The effective `if_seq_no` and `if_primary_term` (from URL or body overlay) are enforced at execution time (`409 version_conflict_engine_exception` on conflict, `404 document_missing_exception` on missing document or tombstone, `200` on match). For `detect_noop` (default `true`), `doc_as_upsert` (default `false`), and `scripted_upsert` (default `false`), `update_document` evaluates exact `"true"` / `"false"` strings alongside JSON booleans.

- **Publication suppression.** Any refusal in this preflight sets `pre_effect_refused = true` before index creation, mutation, or publication, so neither the global engine nor split per-index cell writers (`fast_write`) publish state or auto-create a missing index for it. The request is still counted once in `request_total`. Peer replay (`replay_doc == true`) retains `WriteArgs.from_query` and its existing blank-body decoding (`parse_body` without `check_direct_update_body`) and decode-failure `pre_effect_refused` behaviour; early decode failures such as malformed gzip or 413 remain unchanged outside this preflight, and post-preflight failures inside `update_document` still publish as before.
- **Limits and caveats.**
  - Peer-replay `_update` requests (`_internal/shard/write`) retain `WriteArgs.from_query` and their existing decode-refusal behaviour (blank bodies still decode as `{}`).
  - Outside the top-level `script` type check (string or object), direct `script.params` check (`depth == 1`, object or `null`), guard parsing, and boolean string checks (`doc_as_upsert`, `detect_noop`, `scripted_upsert`), script grammar and other `script` fields (`source`, `id`, `lang`, `options`, etc.) and `_source` remain unchecked at preflight (still scanned for JSON and duplicate-key validity), and decoded key comparison carries the same lossy isolated-surrogate U+FFFD collision limit as bulk `update`.

### Destructive `_aliases` and peer replay guards

Any `_aliases` batch containing a `remove_index` action is treated as destructive and runs through pre-effect wire validation, structural validation, the configured-peer guard, and (when permitted) original-state concrete-only target planning before any mutation or state publication occurs.

- **Wire and structure preflight (HTTP 400).** Before any action runs, raw JSON is scanned for repeated decoded object keys across the whole body whenever any action occurrence has the decoded operation key `remove_index` (including escaped keys, a later occurrence of a repeated top-level `actions` key, or malformed non-array `actions` values containing an entry object or nested arrays). Duplicate keys fail closed with 400 (`json_parse_exception` for a repeated root `actions` key; `x_content_parse_exception` otherwise). The parsed body must be an object containing only a non-empty `actions` array (a non-array `actions` value without wire duplicate keys bypasses parsed destructive validation and fails with 400 `illegal_argument_exception`, `"No action specified"`); each action must be an object with exactly one operation key (`add`, `remove`, or `remove_index`) and only recognised fields (`index` or `indices` — exactly one — for `remove_index`; plus required `alias` for `add` and `remove`, and optional `filter` on `add` only). Index operands (`index`, `indices` entries) and `alias` names must be non-empty strings, and `indices` lists must be non-empty.
- **Filter shape restriction in destructive batches.** On an `add` action inside a destructive batch, `filter` must be an object with exactly one `term` clause whose value is an object with exactly one non-empty field name (not `boost` or `_name`) mapped to a scalar (boolean, integer, string — including `""` — or finite float). Complex or unsupported filter shapes — such as `bool` queries, empty objects, multi-field clauses, or object `term` values — are refused with 400 `x_content_parse_exception` rather than risking mis-targeted deletion.
- **Configured-peer refusal (HTTP 400).** After wire and structural validation pass (so wire duplicate-key failures still fail with 400 `json_parse_exception` for a repeated root `actions` key or `x_content_parse_exception` otherwise, malformed JSON / JSON parser failures fail with 400 `parsing_exception`, parsed destructive-shape failures fail with 400 `x_content_parse_exception`, and non-array `actions` without duplicate keys fails with 400 `illegal_argument_exception`), any otherwise well-formed `_aliases` batch containing `remove_index` fails closed with HTTP 400 `illegal_argument_exception` whenever Raft peers are configured — both at origin and on replay. Standalone nodes and non-destructive alias updates with configured peers continue to work.
- **Original-state concrete-only target planning.** When a destructive batch passes the checks above, targets for every action in the batch (`add`, `remove`, and `remove_index`) are resolved once against the original cluster state before any change is applied to the clone, so an earlier sibling cannot widen or narrow a later operand:
  - Exact alias targets and exact concrete/alias namespace collisions are refused with 400 `illegal_argument_exception`.
  - Wildcards (including `_all`) match concrete indices only and never expand aliases into deletion targets. Hidden dot-prefixed indices are matched only when the pattern starts with `.`.
  - Data stream names and stream write backing indices — whether given directly, matched by wildcard, inside a mixed `indices` array, or referenced via an alias pointing to a stream's write index — are refused with 400 before effects.
  - Intra-batch overlaps with a prior `remove_index` fail the whole batch with 404 before any change: repeated `remove_index`, a later `remove`, or a later `add` on the same concrete target, as well as same-target `add` and `remove_index` in either order.
- **Pre-effect refusal suppresses publication.** When an `_aliases` batch (or its wire/parse/shape/auth/envelope check) is refused before install, Bloodseeker marks it pre-effect refused and publishes nothing, creates no cells, and triggers no refresh for that request.
- **Peer replay document-decode refusal.** On the internal peer-replay path (`_internal/shard/write`), actual JSON parser failures on non-blank bodies for replayed `_doc`, `_create`, and `_update` requests are marked pre-effect refused so nothing is published for them. Empty or whitespace-only replay bodies are decoded as `{}` rather than rejected as malformed JSON, so a replayed `PUT /{index}/_doc/{id}` with a blank inner body can still write and publish an empty document. Non-document replay endpoints (such as index creation, mapping or settings updates, and templates) and post-parse refusals are not covered by this document-decode flag. With Raft peers configured, malformed peer replay envelopes, envelope duplicate keys, destructive alias wire duplicate keys, JSON-decode errors, and destructive-shape failures on alias replays are rejected with 400 before toggling replication or executing, without publishing; syntactically valid non-destructive alias bodies (such as `{"actions":[]}`) still reach alias execution after replication is toggled off. Without peers, `_internal/shard/write` returns 403 before envelope validation.
- **Peer replay bulk refusal (HTTP 400).** When Raft peers are configured, `/_internal/shard/write` refuses any inner bulk route (`/_bulk`, `/{target}/_bulk` where `{target}` does not start with `_`, including extra trailing segments and any HTTP method) with HTTP 400 `illegal_argument_exception` (`peer shard/write does not accept bulk routes`) before replication is toggled off, executed, or published. On the view-backed server path, the refusal increments `request_total` once and returns directly before acquiring the writer gate (without setting `pre_effect_refused`); on the engine path, it sets `pre_effect_refused = true` to suppress publication (also counting once in `request_total`). Neither path publishes. No-peer 403 precedence and canonical envelope validation are preserved — inner paths matching both alias and bulk routes (such as `/_bulk/_aliases`) run canonical alias-envelope / alias-body validation first, which can fail with 400 `x_content_parse_exception` before the bulk-route refusal — and legitimate per-document and admin replays, including `/{index}/_doc/_bulk` where `_bulk` is a document ID, continue to work.
- **Limits and caveats.** Non-destructive `_aliases` batches (requests without `remove_index`) are still not rejected for duplicate keys at the wire layer. Destructive batches reject complex filters rather than claiming full OpenSearch filter parity. Single-index alias writes (`PUT /{index}/_alias/{name}` and `PUT /{index}/_aliases/{name}`) mark decode failures pre-effect refused, and nothing here certifies full parity with OpenSearch or Elasticsearch alias semantics.

### Standalone missing-delete tombstones

On standalone nodes (no configured Raft peers, `peers.is_empty()`), routed direct `DELETE /{index}/_doc/{id}` and routed bulk `delete` items (`/_bulk`, `/{index}/_bulk`) targeting an **existing open plain concrete index** (not an alias, not a data stream name or backing index, no concrete/alias/stream name collision, and never auto-creating an unknown index) with **no version or OCC parameters supplied** (no `if_seq_no`, `if_primary_term`, `version`, or explicit `version_type`, including explicit `version_type=internal`) record a durable kind-2 tombstone when the document is missing on the resolved shard:

- **Response and version/sequence progression.** The request returns HTTP 404 (`result: "not_found"`; in bulk, the item has `status: 404` and does not set `errors: true`, so `errors` remains `false` unless another item fails). Per-ID `_version` starts at `1` on a never-seen ID (or continues from prior deletes), while shard-wide `_seq_no` starts at `0` on an empty shard and strictly advances across all writes and deletes on that shard, across flushes and restarts, so a subsequent `index` gets the next `_version` and `_seq_no`. Split per-index cell writers inherit the node's configured Raft peer list (`peers`), so standalone versus peer-configured behaviour is preserved.
- **Pre-log checks.** Invalid guards, unknown/closed/write-blocked indices, failed shards, empty `_id`, the version ceiling, and sequence exhaustion fail before logging without mutating WAL records, document state, versions, or sequence numbers (the engine restamps the shard slot and sets bulk mode before invoking shard-level checks).
- **Failure semantics.** Direct deletes sync via WAL append (a failed append attempts truncation; a failed truncation marks the shard failed and makes recovery indeterminate, so surviving valid CRC32C frames may replay on reopen). Bulk deletes buffer in memory and sync together via `end_batch` (`flush_wal` failure marks the failing shard failed, with no cross-shard rollback: already-synced shards survive restart, and a failed truncation makes the failed shard's recovery indeterminate). Post-effect failures (such as `?refresh=true` or flush) leave durable tombstones intact.
- **Paths kept on existing `delete_versioned` behaviour.** Internal missing deletes on these paths remain no-ops (writing no tombstone), whereas external-versioned missing deletes (`external`, `external_gt`, `external_gte` with a `version`) continue to log a tombstone under `delete_versioned` so older external writes are refused.
  - Nodes with configured Raft peers (preserving existing peer-origin replication queuing, including `not_found`).
  - Aliases, data streams, data stream backing indices, and concrete/alias/stream name collisions.
  - Deletes with explicit `version_type=internal`, OCC (`if_seq_no`/`if_primary_term`), or external-versioning parameters.
  - `_delete_by_query`, peer replay (`_internal/shard/write`), and direct programmatic wrappers (`BloodseekerEngine.delete_document`, `index_route`, `index_or_cluster`, `bulk`, `bulk_item`).

### `_reindex` writer and data stream destination guards

Before selecting documents, auto-creating a destination index, or running any writes, `BloodseekerEngine.reindex` checks that `dest.index` resolves to an unambiguous, stable concrete writer that is disjoint from every resolved source index. Guard refusals return HTTP 400 `action_request_validation_exception` (`Validation Failed: 1: <reason>;` via `reindex_refusal`).

- **Existing data stream destination refusal.** In `validate_reindex_plan`, top-level, `source`, and `dest` allowlists (`400 parsing_exception`), `source.remote` (`400 illegal_argument_exception`), and `source.size` run before checking for empty or missing `source.index` or `dest.index` (`400 illegal_argument_exception`, `_reindex requires source.index and dest.index`). After that check, `reindex_reject_stream_destination` refuses targeting an exact existing data stream as `dest.index` with 400 `action_request_validation_exception` (`destination [<dest>] is an existing data stream`) before `dest.op_type` preflight validation, source resolution, selection, or index creation. If the destination name also exists as a concrete index or alias, this early check defers to the destination collision refusal below. Data streams remain valid as `source.index`.
- **Literal and resolved writer/source overlap.** After `e.resolve(expr)` expands `source.index`, both literal overlap (`dest.index` matching any resolved concrete source) and resolved writer overlap (for example, `dest.index` is a write alias pointing to a resolved source index) fail with 400 `action_request_validation_exception` before selection or writes.
- **Destination and resolved writer validation.** After stream-destination refusal, source resolution, and the literal overlap check, `reindex_writer_guard` checks:
  - `dest.index` must be a JSON string, and `source.index` must be a JSON string or an array of JSON strings.
  - No namespace collision on `dest.index` across concrete indices, aliases, and data streams.
  - Destination aliases must not have multiple designated writers (`is_write_index`), and every member must be non-empty, unique, listed in cluster state, and loaded.
  - Listed concrete destination indices must be loaded.
  - `dest.index` must resolve through `seeker_ingest.resolve_write_target` to a non-empty concrete writer that does not share its name with any alias or data stream, has consistent listed-vs-loaded index state, round-trips through `resolve_write_target` to the same writer name, and does not equal any resolved concrete source index.
  - If the resolved writer does not yet exist (auto-created writer), matching index/component templates (matching `.ds-<stream>-<digits>` backing index names by `<stream>`) are checked for alias hazards: unnamed aliases, collisions with the writer name or an existing concrete index or data stream, duplicate `(alias, writer)` members, and combinations that would leave more than one designated writer. A non-designated template alias (`is_write_index: false`) contributes `0` to the designated-writer count (note: a single-member undesignated alias remains writable), so it does not trigger the multiple-writer refusal unless the alias already has more than one designated writer (`existing_writers + extra > 1`).
- **Caveat.** Disjoint concrete and alias destinations, array sources, and data stream sources continue to work. These guards do not rewrite filtered or routed aliases and do not certify full OpenSearch `_reindex` parity.

### By-query, `_reindex`, wildcard alias filters, and script `ctx.op`

- **`_delete_by_query` and `_update_by_query` (`by_query_guard.blood`, `search.blood`, `api.blood`).**
  - Top-level body allowlists reject unknown keys with `400 parsing_exception`: `_delete_by_query` allows `query`, `max_docs`, `conflicts`, and `sort`; `_update_by_query` adds `script`.
  - `_delete_by_query` requires a non-empty `query` object or non-empty URL `?q=` (`400 action_request_validation_exception`: `Validation Failed: 1: query is missing;`). URL `?q=` builds a `query_string` query (using optional `default_operator`, default `"OR"`, and `df`) and overrides body `query`.
  - URL `?from=`, `?size=`, and `?pit=` are refused with `400 illegal_argument_exception`.
  - `max_docs` defaults to `1,000,000`; URL `?max_docs=` overrides the default and body `max_docs` overrides the URL. `max_docs: 0` returns an empty `200` response (`batches: 0`).
  - `conflicts` accepts `"abort"` (default) or `"proceed"` (body overrides URL). Matching captures `_seq_no` / `_primary_term` and writes/deletes enforce OCC via `if_seq_no` / `if_primary_term`. On `"abort"`, a `409` appends to `failures`, stops the loop, and returns HTTP `409`. On `"proceed"`, `409` increments `version_conflicts` and is omitted from `failures`, returning HTTP `200`.
  - `sort` accepts a non-empty field name string, a single-key object (`"asc"` / `"desc"` string or object with optional `"order"`), or an array of those.
  - `?expand_wildcards=` accepts only `"open"` (default) or `"none"` (`400` otherwise). Literal, mixed, missing, and closed targets follow `ignore_unavailable` / `allow_no_indices` (`404 index_not_found_exception` for missing targets, `400 index_closed_exception` for closed targets when `ignore_unavailable=false`; empty `200` with `batches: 0` when no open target remains and `allow_no_indices=true`).
  - On `_update_by_query`, matched documents on indices with `_source` disabled are refused with `400 document_source_missing_exception` before any write runs.
  - Preflight, `?refresh` validation, and body decode refusals set `pre_effect_refused = true` to suppress state publication.
- **`_reindex` (`search.blood`, `by_query_guard.blood`, `api.blood`).**
  - Allowlists reject unknown keys with `400 parsing_exception`: top-level `source`, `dest`, `script`, `max_docs`, `size`, `conflicts`; `source` allows `index`, `query`, `size`, `sort`, `remote`, `routing`; `dest` allows `index`, `op_type`, `pipeline`, `require_alias`.
  - Non-null `source.remote` is refused with `400 illegal_argument_exception` (`remote reindex is not supported`). Non-null `source.size` must be a positive integer, `source.query` must be a valid query object, and `source.routing` must be a string.
  - `dest.op_type` accepts `"index"` or `"create"`. `dest.require_alias: true` allows aliases, refuses concrete indices with `400 illegal_argument_exception`, and refuses missing aliases with `404 index_not_found_exception`.
  - `max_docs` precedence is body `max_docs` > body `size` > URL `?max_docs=` > `1,000,000`. An empty resolved source or limit `0` returns an empty `200` (`batches: 0`).
  - Matched documents whose source index has `_source` disabled (or lacks `_source`) are refused with `400 document_source_missing_exception` before destination creation or writes.
  - When a script sets `ctx.op = "delete"`, `_reindex` resolves the destination writer without creating a missing index (skipping if absent) and increments `deleted` only on HTTP `200` (`404` is ignored without failing or counting as deleted).
  - Preflight, `?refresh` validation, and body decode refusals set `pre_effect_refused = true`.
- **Wildcard filtered aliases (`search.blood`, `cache.blood`, `viewread.blood`, `pit.blood`).**
  - `alias_filter` evaluates comma-separated target parts sequentially left to right (treating empty expressions as `_all`) with `*` wildcard matching (`star_glob`).
  - A matching `-exclusion` resets the index's accumulated inclusion, unfiltered flag, and filters. Matching a concrete index or data stream marks the index unfiltered and clears prior filters. Multiple matching filtered aliases combine with `bool.should` (`minimum_should_match: 1`).
  - Wildcard patterns match hidden dot-prefixed indices and aliases only when the pattern itself starts with `.`, so empty, `_all`, or `*` never bypasses a non-hidden filtered alias pointing to a hidden index.
  - `PitContext` snapshots both `aliases` and `data_streams` at open time so alias filter evaluation remains frozen for the PIT's lifetime.
- **Update script validation and `ctx.op` (`painless_update.blood`, `by_query_guard.blood`, `bulk_update.blood`, `engine.blood`, `search.blood`).**
  - On **`_update_by_query` and `_reindex`**, `validate_script_field` (`by_query_guard.blood`) validates `script` before execution: it accepts a non-empty string or an object allowing only `source`, `inline`, `lang` (`"painless"` only when non-null), and `params` (object or `null`), rejects specifying both `source` and `inline` or empty code, and runs static preflight (`check_update_painless`).
  - On **direct `_update` and bulk `update`**, `script` shape and `script.params` are validated by `bulk_update.blood` (leaving `lang` and other keys inside `script` unchecked at preflight). All three paths extract code and params via `script_parts` (`"source"`, then `"inline"`, with `"params": null` treated as `{}`).
  - Static preflight in `check_update_painless` (called on `_update_by_query` and `_reindex`) runs the lexer, `check_update_names`, and parser, rejecting unknown methods/Math functions, any `ctx` access other than `ctx._source` or `ctx.op`, `doc` / `_score` variables, and unknown standalone functions with `400 illegal_argument_exception`. Strict-mode runtime evaluation in `eval_update_painless` (called on `_update`, `_update_by_query`, and `_reindex`) runs the same static checks and additionally rejects removed or non-string `ctx.op` and removed or non-object `ctx._source` with `400 illegal_argument_exception`.
  - In `_update`, existing documents start with `initial_op: "index"` and honour `"index"`, `"noop"`/`"none"`, and `"delete"`; missing documents with `upsert` + `scripted_upsert: true` start with `initial_op: "create"`, allow `"create"`/`"index"`, and treat `"noop"`/`"none"`/`"delete"` as a `200` noop (`{_version: 0, result: "noop", _seq_no: -2, _primary_term: 0}`). In `_update_by_query` and `_reindex`, scripts start with `initial_op: "index"` and honour `"index"`, `"noop"`/`"none"`, and `"delete"`. Any other `ctx.op` fails with `400`.

### Literal `_search` and `_count` target availability

On the engine, concurrent-read, and published-view paths, ordinary `_search` and `_count` requests classify their target expression for `ignore_unavailable` and `allow_no_indices` when the expression is a comma-separated list of **plain literal concrete or missing index names** and the request is not deferred.

- **Eligible expressions.** Each comma-separated part must be written exactly as stored (no leading or trailing whitespace), non-empty, at most 255 bytes, containing no ASCII uppercase letters (only ASCII `A`–`Z` is rejected), not `.` or `..`, not starting with `-`, `+`, `_`, or `<`, and containing none of `*`, `?`, `:`, `<`, `>`, `/`, `\`, ` `, `"`, `#`, or `|`. Bracket and brace characters (`[`, `]`, `{`, `}`) are permitted. If any part names an alias or a data stream, the entire expression defers to the existing resolver unchanged (even when a concrete index shares the name); a data stream's backing indices are concrete names of their own and remain classified as indices. Requests with an `expand_wildcards` query parameter defer as a whole on both `_search` and `_count`; top-level `pit` defers on `_search` only (not `_count`), while `_search` with `scroll` runs literal target availability on the exclusive engine gate (`readonly.blood` and `viewread.blood` still route `scroll` requests to the engine rather than running them on concurrent/view read paths).
- **Validation precedence.** Target eligibility is checked before parsing `ignore_unavailable` and `allow_no_indices`, so deferred requests keep their existing behaviour even when those query values are malformed. On eligible requests, target availability classification runs ahead of the request cache and shard execution (and before shard `preference` validation, so `/live,missing/_search?preference=_bogus` returns 404 while surviving open targets with at least one candidate shard still validate `preference`; e.g., an empty `routing` yielding zero candidate shards skips `preference` validation). Before returning a malformed-boolean error, availability refusal, or explicit empty result, existing validation still runs:
  - `_search`: body parsing, `stored_fields`, `include_unmapped`, and URL checks run before classification; window, search flag, single-search request parsing, `scroll_open_request` (when `scroll` is set), DSL, and aggregation parsing run before returning the error or empty response. For empty scrolls (`ignore_unavailable=true` and `allow_no_indices=true` with no surviving open targets), `collapse` and `search_after` are still rejected (when `req.rank` is absent), and an accepted empty scroll returns `200` with no `_scroll_id`.
  - `_count`: body parsing, count request parsing, and DSL validation run before returning the error or empty response.
  A malformed `ignore_unavailable` or `allow_no_indices` value takes precedence over a missing/closed/empty outcome once those checks pass.
- **Option parsing.** `ignore_unavailable` (default `false`) and `allow_no_indices` (default `true`) use last-occurrence-wins on URL query parameters. Bare or empty values keep the default. Only exact `"true"` and `"false"` strings are accepted; any other value fails with HTTP 400 `illegal_argument_exception` after input validation.
- **Outcomes.**
  - **`ignore_unavailable=false` (default):** any missing literal fails with 404 `index_not_found_exception` naming the first missing literal (missing outranks closed in either order, so both `closed,missing` and `missing,closed` return 404); otherwise any closed literal fails with 400 `index_closed_exception` naming the first closed literal. `allow_no_indices` alone never excuses a missing or closed literal.
  - **`ignore_unavailable=true`:** missing and closed literals are filtered out, and any surviving open literals execute normally in expression order without duplicates. If no open literal remains: `allow_no_indices=true` returns an explicit empty result (`0` shards, `0` hits/count — aggregations still reduce over zero shards, no `_scroll_id` is returned for `scroll`, and the request never implicitly expands to `_all`), while `allow_no_indices=false` returns 404 `index_not_found_exception` (naming the first missing literal when only missing literals were present, or `"no such index"` when a closed literal was present in either order).
- **Cache safety.** When unavailable literals are filtered away, the request cache key is built from the surviving open literal list (rather than the raw expression) together with the query parameters and each index's generation and closed flag (for non-pinned indices; single-node pinned `-1` indices key by schema, pin epoch, current result/inner windows, and per-shard mapping identities — see [Disabled-refresh visibility](#disabled-refresh-visibility-refresh_interval--1)), avoiding stale cached replies for closed or missing targets. A wholly open list keeps its raw expression form (duplicates included) so nested-count eligibility and the cache key see it as sent.
- **Caveats.** Aliases, data streams, wildcards, exclusions (`-`), `expand_wildcards`, `pit`, `_msearch` items with `scroll`, `_internal/shard/search`, `_internal/shard/get`, and shared write resolvers remain unchanged. Semicolon (`;`) query-parameter splitting is not enabled.

### `_msearch` literal target availability and preflight

- **Framing (`check_msearch_frame`).** An empty body fails with `400 parse_exception` (`request body or source parameter is required`). A non-empty body without a trailing `\n` fails with `400 illegal_argument_exception` (`The msearch request must be terminated by a newline [\n]`; CRLF satisfies this). A blank-only body with 1 newline fails with `400 action_request_validation_exception` (`Validation Failed: 1: no requests added;`); a blank-only body with more than 1 newline fails with `400 parsing_exception` (`Failed to parse content to map`). A lone valid JSON object header with 1 newline also fails with `400 action_request_validation_exception` (`Validation Failed: 1: no requests added;`). An odd trailing line after one or more complete pairs leaves the preceding complete pairs intact.
- **Whole-request pair-order preflight (`check_msearch_pairs`, `msearch_params`, `check_msearch_dsl`).** Preflight runs in order: framing, complete-pair validation in wire order (header then body) plus the URL window when at least one complete pair is present, URL option/parameter checks, and query/`post_filter` DSL parsing across all complete pairs, before any item executes.
  - **Header checks (`check_msearch_header_line`).** A duplicate top-level key fails with `400 json_parse_exception` (`Duplicate field '<name>'`). Malformed header JSON fails with `400 json_e_o_f_exception` (input ended inside a value) or `400 json_parse_exception` (including trailing content). Non-object headers (`null`, scalars, strings, arrays) pass through without metadata key checks. Object headers enforce the 22-key metadata allowlist in wire order (`400 illegal_argument_exception`, `key [<name>] is not supported in the metadata section`): `index`, `indices`, `search_type`, `searchType`, `ccs_minimize_roundtrips`, `ccsMinimizeRoundtrips`, `request_cache`, `requestCache`, `preference`, `routing`, `allow_partial_search_results`, `expand_wildcards`, `expandWildcards`, `ignore_unavailable`, `ignoreUnavailable`, `allow_no_indices`, `allowNoIndices`, `ignore_throttled`, `ignoreThrottled`, `cancel_after_time_interval`, `cancelAfterTimeInterval`, and `phase_took`. `allow_partial_search_results` accepts only boolean or exact `"true"` / `"false"` string (`400 illegal_argument_exception` otherwise). `ignore_unavailable`, `ignoreUnavailable`, `allow_no_indices`, and `allowNoIndices` accept `null`, boolean, exact `"true"` / `"false"`, or `""` (other strings or types fail with `400 illegal_argument_exception`). Explicit `"index": null`, `"indices": null`, or top-level `null` array elements fail with `400 illegal_argument_exception` (`index must not be null`) — an intentional `400` refusal rather than upstream OpenSearch/Elasticsearch `500 null_pointer_exception`. Non-string `index`/`indices` values exceeding depth `32` or `256` nodes fail with `400 illegal_argument_exception` (`index metadata exceeds maximum nesting or size`).
  - **Body checks (`check_msearch_body_line`).** Malformed body JSON fails with `400 json_e_o_f_exception` or `400 json_parse_exception` (trailing content after a complete JSON value is left to the item). Non-object bodies fail with `400 parsing_exception` (`Expected [START_OBJECT] but found [<token>]`). Window checks run in wire order for negative integer `from`/`size`, `top_hits` window, and malformed nested `inner_hits`, plus non-integer (`400 number_format_exception`) or negative (`400 illegal_argument_exception`) string `from`/`size`, followed by `stored_fields` and `include_unmapped`.
  - **URL checks (`check_url_window`, `msearch_params`, `check_msearch_dsl`).** After complete pairs pass, URL `from`/`size` windows are checked (when at least one complete pair exists), then URL `ignore_unavailable` (default `false`) and `allow_no_indices` (default `true`) are validated (last occurrence wins; bare or empty keeps the default; exact `"true"`/`"false"` only; other values fail with `400 illegal_argument_exception` ahead of unrecognized URL parameter checks). Unrecognized URL parameters fail next, now including `request_cache` alongside `_source`, `_source_excludes`, `_source_includes`, `allow_partial_search_results`, `fields`, `include_unmapped`, `preference`, and `stored_fields`. Query and `post_filter` DSL parsing then runs across all complete pairs.
- **Per-item targets and option inheritance.** Behaviour is identical across engine `msearch`, concurrent `msearch_read`, and published split-view `view_msearch`.
  - **`index` / `indices` wire-order extraction (`msearch_target`).** The last `index` or `indices` key in wire order wins. String `""` or empty array `[]` searches all open indices (overriding any path index). A non-empty string splits on commas and follows literal target availability (`ignore_unavailable`, `allow_no_indices`, missing outranking closed, 0-shard empty item versus item `404`/`400`). Non-empty array elements — and non-string scalars or objects converted to Java `String.valueOf` text (with nested `null` rendered as `"null"`, arrays as `[a, b]`, and objects as `{k=v}`) — are atomic targets never split on commas, even when mixed with aliases or wildcards or under `scroll`/`expand_wildcards`/`pit` (with `pit` receiving a non-empty expression so the item fails with `400` `[indices] cannot be used with point in time`).
  - **Option inheritance (`msearch_item_options`).** Header `ignore_unavailable`/`ignoreUnavailable` and `allow_no_indices`/`allowNoIndices` override URL values per item in wire order; `null` or `""` resets that field to the URL value.
  - **Per-item deferral.** `scroll`, `pit`, `expand_wildcards` (URL or non-null header `expand_wildcards`/`expandWildcards`), empty targets, aliases, data streams, and comma-free wildcard, exclusion (`-`), prefix (`+`), date-math (`<`), or `_all` expressions defer to existing resolution without breaking the no-comma-split array invariant.
- **Non-goals and caveats.** `expand_wildcards` execution semantics, `ignore_throttled`, `?source=` URL body transport on `_msearch`, and semicolon (`;`) query delimiters remain outside this contract.

### `_mget` transport, validation, literal targets, and live version checks

- **Transport and media types (`mget_transport.blood`).** On external HTTP `_mget` requests (`GET`/`POST /_mget` and `/{index}/_mget`), nonempty bodies require a single syntactically valid RFC 9110 §5.6.2 `type/subtype` `Content-Type` header (`application/json`, `application/x-ndjson`, `application/vnd.opensearch+json`, or `application/vnd.elasticsearch+json; compatible-with=7|8` paired with a single matching `Accept` header carrying `application/vnd.elasticsearch+json` and the same `compatible-with` value). Duplicate or malformed `Content-Type` headers (and malformed `compatible-with` parameter syntax) fail with `400 content_type_header_exception`; absent or unsupported media types return a flat `406`. Embedded and internal replay `_mget` calls without a `Content-Type` header bypass the missing-header `406` refusal (explicit `Content-Type` headers are still validated). Empty bodies fall back to URL `source` + `source_content_type` (missing `source` → `400 parse_exception`, missing `source_content_type` → `500 illegal_state_exception`, malformed `source_content_type` → `400 illegal_argument_exception`, unsupported → `500 illegal_state_exception`). Whitespace-only bodies and URL sources fail with `400 parsing_exception` (`unexpected token [null], expected [START_OBJECT]`) rather than decoding as `{}`.
- **Duplicate keys, request shape, and URL validation (`mget_keys.blood`, `mget_validate.blood`, `mget_url.blood`).** Repeated decoded keys anywhere in the body fail with `400 json_parse_exception` (`Duplicate field '<name>'`) after validating the prefix up to the duplicate, preserving open-container provenance (so synthetic closes of still-open containers do not count as completed direct objects) and raising earlier deferred numeric or selector errors first. Entry parsing enforces top-level `docs`/`ids` arrays, rejects unknown entry fields (`400 parse_exception`) and removed `fields` (`400 parsing_exception`), validates nested transparent objects inside arrays, rejects completed direct objects on non-`_source` entry fields (including direct `stored_fields` objects), and validates `_mget` URL parameters (`_source`, `_source_includes`, `_source_excludes`, `stored_fields`, `routing`, `preference`, `realtime`, `refresh`, `index`, `fields`, `pretty`, `human`, `error_trace`, `filter_path`, `format`, plus `source`/`source_content_type` only when reading from URL source), collapsing duplicate `_source*` and `stored_fields` URL selectors to their last occurrence.
- **Literal targets and routing (`mget_validate.blood`, `retrieval.blood`, `viewread.blood`).** Each item's target resolves literally to a concrete index, a single-index alias, or an unambiguous single-backing data stream; empty or whitespace-padded names, `_all`, `*`, `,`, and leading `-` fail per item with `index_not_found_exception`, and multi-index aliases, multi-backing streams, or ambiguous alias/stream collisions fail per item with `illegal_argument_exception`. URL `routing` applies to items that omit per-item `routing`, while an item's explicit `routing` overrides the URL value across both engine and published-view lookups.
- **Live version selectors and `stored_fields` (`mget_version.blood`, `retrieval.blood`, `viewread.blood`).** Per-item `version` and `version_type` (`internal`, `external`, `external_gt`, `external_gte`) are parsed in wire order across fields and nested array objects, preserving exact finite numeric token spellings (such as `9223372036854775808` and `version_type: -0`). Live version checks run before `stored_fields` projection; a version mismatch on an existing document returns HTTP `200` with an item-local `version_conflict_engine_exception` naming the concrete resolved index, owning shard, and index UUID. On the engine path, merged index mappings are reused across items targeting the same concrete index.
- **Caveats.** Non-finite IEEE-754 numeric literals (for example `1e400`, exceeding `f64` range) are rejected during generic JSON decoding (`400 parsing_exception`, `"number out of range [...]"`) before `_mget` selector range quoting runs. Fast-cell routing (`fast.blood`) declines transport-refusal, URL-source, duplicate-key, cross-index, and deferred-selector `_mget` requests so the engine handles them.

### Sorting, missing sentinels, and `search_after` cursors

- **Numeric precision & signed-zero ordering (`columns.blood`, `search.blood`, `merge.blood`).** Integer `min`/`max` sort keys compare exact `i64` values past `2^53` without `f64` rounding, and mixed integer/float sort values compare exactly. Ordinary field sorts distinguish `-0.0` ahead of `+0.0` / `0` across shard ranking and cross-shard merge (`compare_sort_numbers`), while `_score`, `_doc`, `_shard_doc`, `_id`, `_geo_distance`, `_script`, and inferred keys keep standard numeric comparison. Non-`_score` field sort directions (`asc`/`desc`) are matched case-insensitively in cross-shard merge.
- **Missing sentinels & `Infinity` wire format (`sort_check.blood`, `search_types.blood`, `expand.blood`).** Default `_first`/`_last` missing sentinels on numeric and `date` fields rank and report as the sort type's far bound (`i32` for `integer`, `i64` for `long`/`date`, `±Infinity` for `float`/`double`, or the requested `numeric_type` bound for `double`/`long`/`date`), with `Infinity` and `-Infinity` serialized as JSON strings on the wire (`wire_sort_value`). Numeric string `missing` values on number fields are typed as numbers (exact `i64` for non-float types when parseable, else finite `f64` or literal `Infinity`/`+Infinity`/`-Infinity`). On integer field types (`long`, `integer`, `short`, `byte` — excluding `float`, `double`, and `rank_feature`) without `numeric_type: double`, a float `-0.0` or string `"-0.0"` `missing` value is coerced to integer `0` so missing rows tie with integer `0` cursors. Multi-shard deferred collapse expansion (`expand_groups`) threads each index's merged mapping (`e.merged_mapping` / published `p.mapping`) so shards missing a dynamically mapped field use the same effective sort type.
- **Mapped `numeric_type`, `search_after` cursors, and simple sort preflight (`sort_options.blood`, `fields.blood`, `sort_preflight.blood`).** `numeric_type: double` ranks and reports numeric fields as floats; `numeric_type: long` / `date` casts `float`/`double` `min`/`max` keys to integer/date; `numeric_type: date_nanos` is declined by simple sort preflight so strict shard validation rejects unsupported conversions with `400`. On ordinary HTTP `_search` and `_msearch` `match_all` (or `constant_score` wrapping `match_all`) field sorts without advanced features (`scroll`, `pit`, `rank`, `knn`, `hybrid`, `collapse`, `post_filter`, `rescore`, `aggs`, `suggest`, `search_after`, `script_fields`, `runtime_mappings`, `docvalue_fields`, `highlight`, `min_score`, `explain`, `profile`), per-index simple sort preflight validates sort options and effective field definitions across shards (independent of nested-count read eligibility and preserving `routing`/`preference` shard selection). Quoted `"-0"` on ordinary `float`/`double` field `search_after` cursors (without `numeric_type`) is read as float `-0.0` to preserve its sign.
- **Caveats.** Unquoted/quoted `-0.0` `search_after` cursors on `long` fields still compare as float `-0.0` rather than integer `0` in ascending order; `_internal/shard/search` and non-simple queries remain on the strict per-shard path.

### Graph-aware match and match_phrase scoring and analyzer overrides

- **Query-time `analyzer` overrides and validation (`traits.blood`, `reader.blood`, `bound_reader.blood`, `view.blood`, `exec.blood`, `lib.blood`, `parse.blood`, `object.blood`, `simple_query.blood`, `query_string.blood`).** `match`, `match_phrase`, `match_phrase_prefix`, `match_bool_prefix`, `multi_match` / `combined_fields` (all types including `cross_fields`, `phrase`, `phrase_prefix`, and `bool_prefix`), and `simple_query_string` accept a string-only query-time `analyzer` parameter (`null` or non-string fails with `400`). Each validates existence against the shard's `AnalyzerRegistry` (`has_analyzer` via `check_analyzer`) upfront before wildcard, 0-field, value-field, or `"*"` short-circuits, failing with `400 illegal_argument_exception` (`failed to find analyzer [<name>]`) on unknown analyzer names. When non-empty and known, `analyze_query` delegates to `ShardReader.analyze_with(analyzer_name, text)` — implemented across `ShardView`, `BoundShard`, `ShardSlot`, and `PublishedShard` via `TextAnalyzer.analyze` — instead of the field's search analyzer (on `match`, value-typed fields take `scan_values` after `check_analyzer`; `analyzer: "keyword"` goes through `analyze_query` -> `r.analyze_with("keyword", text)`; `query_string` still initializes `MatchPhrase.analyzer` to `""`). Wildcard field expansion (`with_field`) and `nested`/percolate evaluation (`object.blood`: `object_match`, `object_match_text`, and `object_phrase`) forward `analyzer`.
- **Token-graph `match` (`position_length > 1` articulation segments).** When `has_graph` detects any token with `position_length > 1`, `graph_segments` cuts the token graph where no token spans across, capping path enumeration per segment at `GRAPH_PATHS = 256`. Each path uses path-relative positions (`step_rel = rel + (next - at)`), collapsing `position_length > 1` edges to `+1` while preserving stopword holes and duplicate paths emitted by analyzers (such as `word_delimiter_graph`):
  - **Multi-position segments (`end > first + 1`, side paths):** alternative path clauses (`phrase_hits` with `slop = 0` for multi-term paths, `term_hits` for single-term non-fuzzy paths, or `fuzzy_hits` for single-term fuzzy paths) combine with Boolean `SHOULD` sum (`dis_max = false`).
  - **Single-position multi-term segments (`end == first + 1`):** score as `SynonymQuery` (`synonym_hits`) when non-fuzzy, and as `dis_max` (`dis_max = true`) over `fuzzy_hits` when fuzzy.
  - Segments combine with `minimum_should_match` (`msm_need`), `dis_max = false`, and the query `boost`.
- **Token-graph `match_phrase`.**
  - **`slop == 0` (`graph_span_phrase_hits`, `spans.blood`):** evaluates `SpanNear` over articulation segments of `SpanOr` over exact paths with a single weight summed once per unique query term (skipping terms with `df == 0`). `raw_term_spans` preserves duplicate postings at identical positions, `graph_or_spans` preserves duplicate branch spans sorted ascending by `(start, end)`, and `graph_near_ordered_doc` advances clause cursors monotonically without backtracking (matching Lucene `NearSpansOrdered` behaviour on interior shorter spans and multi-segment holes).
  - **`slop > 0` (`graph_all_paths`):** enumerates complete finite paths across the whole token graph (capped at `GRAPH_PHRASE_PATHS = 1024`) with path-relative positions. Single-term paths score as `term_hits` and multi-term paths as `phrase_hits` with `slop`, combined with Boolean `SHOULD` sum (`dis_max = false`) and query `boost`.
- **Non-graph `match_phrase` and `phrase_hits`.** A single-position non-graph `match_phrase` rewrites to `term_hits` for one term (preserving duplicate-position `tf`) or `synonym_hits` (with `boost`) for multiple terms at one position. In `phrase_hits`, single-term groups use `raw_term_spans` to preserve duplicate postings at identical positions, and IDF accumulation skips terms with `df == 0`.
- **Scope and caveats.** Existing `span_*`, `intervals`, and `match_phrase_prefix` span helpers are unchanged.
- **`simple_query_string` operator semantics, flags, and option validation (`simple_query.blood`, `parse.blood`).**
  - Follows Lucene `SimpleQueryParser` operator rules and OpenSearch 2.19 leaf queries: `+` AND, `|` OR, `-` NOT, `"..."` phrases (with `~n` slop when `NEAR` or `SLOP` is enabled; `""~n` is consumed adding nothing), `*` prefix, `~[n]` fuzzy (clamped to `2`; `0` edits falls back to `Match`), `(...)` precedence, and `\` escapes. Unmatched quotes and `(` are ignored; operator-change and parenthesis nesting are bounded by `MAX_QUERY_DEPTH`.
  - After option, `default_operator`, `analyzer`, and `flags` validation, a standalone trimmed `*` returns `match_all`. Empty parses return `match_none`, and negated bare-punctuation terms (when non-fuzzy or `edits == 0`) and negated bare-punctuation phrases are skipped rather than matching all documents.
  - Honours `flags` (default `ALL`): integer `-1`, or a trimmed case-insensitive `|`-separated list of `AND`, `OR`, `NOT`, `PREFIX`, `PHRASE`, `PRECEDENCE`, `ESCAPE`, `WHITESPACE`, `FUZZY`, `NEAR`, `SLOP`, `ALL`, and `NONE`. Unknown or empty flag tokens, other integers, string `"-1"`, and `null` (or other non-string/non-int values) are rejected with `400`.
  - Supports query-time `analyzer` (string only; `null` or non-string rejected with `400`), forwarded to `Match` and `MatchPhrase` clauses. `Prefix` and `Fuzzy` clauses do not carry a per-query `analyzer` override and remain lowercased.
  - Explicitly rejects unsupported options with `400` rather than silently ignoring them: `minimum_should_match`, `quote_field_suffix`, non-default `analyze_wildcard: true`, `fuzzy_transpositions: false`, `auto_generate_synonyms_phrase_query: false`, and any unknown keys. Allowed options are `query`, `fields`, `default_operator` (`"or"`/`"and"`), `analyzer`, `flags`, `boost`, `_name`, `lenient`, `locale`, `lowercase_expanded_terms`, `all_fields`, `fuzzy_prefix_length`, `fuzzy_max_expansions`, and the defaults `analyze_wildcard: false`, `fuzzy_transpositions: true`, and `auto_generate_synonyms_phrase_query: true`.

### Analyzer defaults, OpenSearch search precedence, and mapping validation

- **Implicit vs explicit `"standard"` and mapping serialization (`schema.blood`, `mapper.blood`).** `FieldMapping.new` leaves `analyzer` empty (`""`) for all field types (including `text`). `FieldMapping.to_json` emits `"analyzer"` whenever non-empty, preserving explicit `"analyzer": "standard"` and stamped `"analyzer": "default"` across `GET /_mapping` and restarts while omitting `"analyzer"` on unconfigured implicit `text` fields. On non-overlay mapping merges (`!overlay`), omitting `analyzer`, `search_analyzer`, or `normalizer` preserves the existing field's setting. `text_value` keys its per-document token memo by `(f.analyzer, raw)` so implicit and explicit `"standard"` fields on the same document never collide.
- **Built-in `standard`/`keyword` isolation and index `default`/`default_search` (`traits.blood`, `analysis/src/lib.blood`, `index/src/view.blood`).** `AnalyzerRegistry` keeps separate `builtin_standard` and `builtin_keyword` chains that custom analyzers cannot overwrite. `"default"` is always registered (defaulting to `builtin_standard` unless overridden in `settings.analysis.analyzer`, which sets `custom_default`); `"default_search"` is registered only when explicitly configured in `settings.analysis.analyzer` (requesting it when unconfigured returns `400`). Indexing uses explicit `f.analyzer`, otherwise custom `default`, otherwise `builtin_standard` (`analyze_default`). Search (`Shard.r_analyze_field`, `for_search: true`, after query-time `analyzer` override) follows OpenSearch precedence: explicit `field.search_analyzer` > index `default_search` (when `has_default_search()`, even when `field.analyzer` is explicitly set) > explicit `field.analyzer` > index `default` > `builtin_standard`. For unmapped fields, search uses `default_search` when configured, otherwise `analyze_default`. Non-`text` fields keep exact/normalizer behavior.
- **`_analyze` (`analysis/src/lib.blood`, `docs.blood`, `viewread.blood`).** Both engine and published-view `/_analyze` routes delegate to `AnalyzerRegistry.analyze_for_mapping` / `analyze_request`. Combining `field` with `analyzer`, `normalizer`, `tokenizer`, `filter`, or `char_filter`, combining `analyzer` with `normalizer`, or combining custom components with `analyzer`/`normalizer` returns `400`. `field` uses a `text` field's indexing analyzer (`f.analyzer`, else custom `default`, else `builtin_standard`, not `search_analyzer`), uses `f.normalizer` or unshadowed `builtin_keyword` for `keyword` fields (even when a custom `"keyword"` analyzer is defined), and uses custom `default` or `builtin_standard` for other, unmapped, or parameterless calls.
- **Pre-mutation validation and `"default"` stamping (`engine.blood`, `admin.blood`, `schema.blood`, `mapper.blood`).** `validate_mapping_analyzers` recursively checks `analyzer`, `search_analyzer`, and `normalizer` across `properties`, `sub_fields`, and `dynamic_templates`, failing with `400 mapper_parsing_exception` on unknown names. `create_index` validates and stamps `"default"` onto implicit `text` fields before touching disk or creating shards (when `has_custom_default()` holds). `put_mapping` validates across all targets before mutation and uses `IndexMapping.stamp_new_defaults` per index and per shard so only newly introduced `text` fields/sub-fields are stamped `"default"` without overwriting existing fields' analyzers. Dynamically inferred `text` fields are stamped `"default"` when `analyzer.has_default()` holds. `put_settings` validates all resolved targets (including `AnalyzerRegistry.from_settings` and `validate_mapping_analyzers`) in Phase 1 before mutating any target in Phase 2.
- **Token categories, Java whitespace, and `html_strip` end offsets (`analysis/src/tokenizer.blood`, `chars.blood`, `filter.blood`, `charfilter.blood`).** The `standard` tokenizer recognises expanded BMP emoji / `Extended_Pictographic` ranges (`U+00A9`, `U+00AE`, `U+203C`, `U+2049`, `U+2122`, `U+2139`, `U+2194..=U+2199`, `U+21A9`, `U+21AA`, `U+231A..=U+231B`, `U+2328`, `U+23CF`, `U+23E9..=U+23F3`, `U+23F8..=U+23FA`, `U+24C2`, `U+25AA..=U+25AB`, `U+25B6`, `U+25C0`, `U+25FB..=U+25FE`, `U+2600..=U+27BF`, `U+2934..=U+2935`, `U+2B05..=U+2B07`, `U+2B1B..=U+2B1C`, `U+2B50`, `U+2B55`, `U+3030`, `U+303D`, `U+3297`, `U+3299`, and `U+1F000..=U+1FAFF`), emits Regional Indicator pairs (`U+1F1E6..=U+1F1FF`) as a single `<EMOJI>` token, keeps a trailing `U+FE0F` emoji presentation selector attached to its preceding emoji, and treats `U+2018` as mid-word punctuation between two digits or two letters. `is_space`, `trim_space`, and the `trim` token filter follow Java whitespace (including `U+001C..=U+001F`, excluding `U+0085`, `U+00A0`, `U+2007`, and `U+202F`); `is_symbol` continues to use `std.text.is_whitespace`. `html_strip` calls `Mapped.close_gaps` to extend end offsets across stripped gaps to the next mapped start (or `source_len` at EOF), matching Lucene `HTMLStripCharFilter`.
- **Analysis lifecycle immutability and template validation (`schema.blood`, `admin.blood`, `pipelines.blood`, `templates.blood`).**
  - `PUT /_mapping` rejects changing an existing `text` field's effective `analyzer` (`400 illegal_argument_exception`, resolving an omitted existing analyzer to `"default"`), checking both the index mapping and each shard's dynamic mapping all-or-nothing across targets (`IndexMapping.check_analyzers`). Omitting `analyzer` on an existing field or on subfield additions remains allowed.
  - `PUT /_settings` rejects updating static `index.analysis` on open indices (`400 illegal_argument_exception`); updating `analysis` remains allowed on closed indices.
  - `PUT /_cluster/settings` rejects non-object `persistent`/`transient` patches and any `index.analysis` or `index.analysis.*` key (dotted or nested) with `400 illegal_argument_exception`, validated two-phase across both `persistent` and `transient` before mutating either.
  - `PUT /_index_template/{name}` verifies all `composed_of` component templates exist and validates composed settings/mappings analyzers (`400 illegal_argument_exception`); `PUT /_template/{name}` validates its settings/mappings analyzers (`400`, preserving the underlying error); `PUT /_component_template/{name}` re-validates existing composable templates that reference it in `composed_of` before storing.

### Disabled-refresh visibility (refresh_interval: -1)

- **Scope (`pin_read.blood`).** Active on single-node servers (no configured Raft peers) for open indices with `index.refresh_interval` `< 0` (for example `"-1"`). Indices with `refresh_interval >= 0` continue live auto-preparation on read, and multi-node clusters keep existing live behavior.
- **Pinned vs realtime reads (`search.blood`, `viewread.blood`, `readonly.blood`, `docs.blood`, `pit.blood`, `vectors.blood`, `vector_shape.blood`).** Searchable reads (`_search`, `_count`, `_msearch`, `_knn_search`, scroll open, `_explain`, `_delete_by_query`/`_update_by_query`/`_reindex` source selection, `POST /{index}/_pit` / `POST /{index}/_search/point_in_time`) read the index's held published snapshot without triggering a refresh of buffered writes. Realtime point reads (`GET`/`HEAD` `/_doc`, `/_source`, `_mget`) and default `realtime=true` `_termvectors`/`_mtermvectors` see buffered writes immediately without replacing the pin; `realtime=false` `_termvectors`/`_mtermvectors` read the pinned snapshot.
- **Publication & pin lifecycle (`admin.blood`, `api.blood`, `docs.blood`, `pin_transition.blood`).** Writes become searchable on explicit `POST /_refresh`, `?refresh=true` or bare `?refresh` on direct or bulk writes (republishing only touched shards on single-node `-1` indices), `?refresh=true` or bare `?refresh` on `_reindex`/`_update_by_query`/`_delete_by_query` (republishing all shards of touched `-1` indices; invalid `?refresh` values fail with `400 illegal_argument_exception` before execution), `_close` + `_open`, startup recovery, or leaving `-1` via `PUT /_settings`. Entering `-1` from `>= 0` via `PUT /_settings` refreshes and pins the pre-change state and retains a clone-free writer transition proof (`PinTransitionProof`) only when the settings delta is limited to `refresh_interval` plus permitted read-time settings (`max_result_window`, `max_inner_result_window`, `requests.cache.enable`); combining `refresh_interval: -1` with an incompatible setting change in the same `PUT /_settings` call issues no proof and fails closed until `POST /_refresh` (`index.analysis` itself is rejected with `400` on open indices and may only be updated while closed). Staying at `-1` (`-1 -> -1`) or changing only permitted read-time settings preserves the pin while enforcing the updated limits immediately.
- **Schema validation, added fields & fail-closed refusal (`pin_read.blood`, `sort_check.blood`, `pit.blood`, `view.blood`).** Pinned reads validate schema compatibility against the held pin (O(shards) fast path via steady-state witness identities or a retained `PinTransitionProof`, falling back to a full settings and mapping compatibility check). Additive mapping changes (`PUT /_mapping` adding fields/sub-fields and unrefreshed dynamic fields) remain readable: queries on newly added fields return 0 hits against the frozen snapshot, while sortable top-level field sorts on newly added fields succeed (`200`) with missing values and zero `_source` fallback (newly added `text` fields without `fielddata: true` and `_geo_distance` sorts without `ignore_unmapped` still return `400`). Open PITs also resolve the current index mapping for top-level sort validation while keeping frozen shard snapshots. Unproven partial pins and incompatible settings/mapping changes without refresh (including mixed-settings partial pins; `index.analysis` updates on open indices are rejected with `400`) fail closed with `503 unavailable_shards_exception` until `POST /_refresh` captures a fresh pin. Missing pins (for example after a startup/restore pin-capture failure) fail closed with `503 unavailable_shards_exception` (including on `POST /_refresh`, which requires an existing fitting pin) until `_close` + `_open` or leaving `-1` via `PUT /_settings`. Failed merged mappings remain `503 unavailable_shards_exception` while live shard mappings fail to merge.
- **Request cache & metadata (`cache.blood`, `admin.blood`, `cat.blood`, `viewread.blood`).** Request cache keys for pinned indices key by schema, pin epoch, current `max_result_window` and inner window, alias generation, and per-shard mapping identities (honoring current `requests.cache.enable`), so ordinary unrefreshed writes continue hitting cache while `_refresh`, `?refresh=true`, `_mapping`, dynamic mapping additions, `_settings`, `_aliases`, `_close`/`_open`, and delete+recreate invalidate immediately. `_stats`, `_cat/indices`, and `_cat/shards` report pinned snapshot document counts (`stats_docs`, roots + nested), and `_cat/count` reports pinned root document counts (`doc_count`).
- **Limits and caveats.** Non-`-1` positive `refresh_interval` values (such as `1h`) still prepare on search rather than refreshing on a background timer, multi-node clusters do not activate pin reading, and `?refresh=wait_for` does not block waiting for a future refresh.

### Other behaviour to know

- Unlisted paths (including `_search/template`) are rejected with a 400 and wrong methods with a 405, rather than running a parent route.
- `GET` and `HEAD` on a missing alias name return 404.
- `_cat/indices` and `_cat/shards` count nested rows, as `_stats` does; `_cat/count` counts root documents.
- `geotile_grid` takes `precision` 0–29 (default 7), `bounds` and `size` (default 10,000). A shard with more than 65,536 cells fails the request.
- Ingest `sort` works as in OpenSearch. `uri_parts` is an Elasticsearch processor: OpenSearch 2.19.2 does not have it, so a pipeline using it cannot be shared with OpenSearch.

### Search results and analysis

- Do not assume the same scores, ranking or tokens as OpenSearch. BM25 statistics, length norms, synonym scoring, the `english` / Porter stemmers, word delimiter and shingle filters follow OpenSearch 2.x behaviour more closely than before, but are independent implementations and tie order can differ. Compare your own queries, including the order of the first page.
- Scripts support a subset of Painless. There is no `_scripts` API, so stored scripts are not available.
- Analysis files (`stopwords_path`, `mappings_path`, `rules_path`) are not read; use inline lists.
- Plugins cannot be installed. `_nodes` lists `analysis-icu` and `analysis-phonetic` so clients that check for them proceed; that does not mean every option of those plugins exists.
- A result window (`from` + `size`) is limited by `index.max_result_window`, 10,000 by default.
- **Suggest-only search semantics (`core/src/search_types.blood`, `query/src/search.blood`, `http_api/src/search.blood`).** Non-object `"suggest"` values (`null`, booleans, numbers, arrays, strings) fail with `400 parsing_exception` (`Unknown key for a <token> in [suggest].`). A search with `"suggest"` (including `"suggest": {}`) when `aggs`/`aggregations` are empty or omitted and `query`, `?q=`, `knn`, `hybrid`, and `rank` are absent — even when `post_filter` is present — skips document scoring and returns `0` hits with `max_score: null` (omitting `"suggest"` when empty), matching OpenSearch `2.19`; `_count` still counts matching documents.

### Operations

- Request bodies are limited to 100 MB by default (`http.max_content_length`).
- No Java transport protocol: Bloodseeker cannot join an OpenSearch cluster, open its data directory or Lucene files, or restore its snapshots.
- Security is off by default, and TLS should end at a proxy. See the [README](../README.md#security-and-tls).
- Upgrades are one-way. See [Upgrading Bloodseeker](#upgrading-bloodseeker).

## Upgrading Bloodseeker

**Never mix binary generations on a data directory after writes.** A newer binary reads older data, but stores text field lengths that an older one misreads without reporting an error. Once a newer binary has written, do not start an older one on that directory, and do not do a rolling upgrade of a cluster that is taking writes.

1. Stop writes, stop every node, and copy each data directory. Keep the copies and the old binary.
2. Upgrade all nodes before starting any writes.
3. Before creating indices, re-submit affected templates (see [Templates and result windows](#templates-and-result-windows)).
4. Rebuild text indices: create new indices and load them from your original source (or `_reindex`, subject to the limits above), check them, then switch aliases.

Rebuilding is required for indices using the `english` analyzer, Porter stemmers (including `stemmer` with `language: english`), `word_delimiter`, `word_delimiter_graph` or `shingle`: old segments keep old terms and positions while new writes and queries use new ones, and nothing detects the mix. It is also needed for matching relevance scores wherever tokens share a position (for example synonyms).

To roll back, stop every node and start the old binary on the **untouched copies**, then replay the writes made since.

### Templates and result windows

Before creating indices, re-submit affected templates that overlap another template to the API that originally created them: `_template` for legacy templates and `_index_template` for composable templates. Use the original definitions, re-submit component templates first, and keep legacy and composable names distinct (one name holds one template). Do not rebuild templates from GET responses: both list APIs can return either kind without identifying the original API. When older stored templates do not record their kind, an ambiguous overlap keeps the previous priority-only selection; once affected templates are re-submitted, composable templates take precedence over legacy ones before priority is compared.

An omitted `max_result_window` inherits from a lower template layer or leaves the 10,000 default; explicit `10000` overrides it with 10,000; `null` resets it to 10,000 and reads back as `null`. Some older stored templates do not distinguish omission from explicit `10000` (both read `10000`), so restore the original definition if inheritance matters. Some older builds reject `null` in a template; submit it again after upgrading if needed.

Re-submitting templates does not change existing indices or their limits, including after restart. Snapshot restore does not restore templates: restoring an old index, even under a new name, keeps its saved settings rather than current templates. Back up data directories before upgrading, and test restored or renamed copies before switching clients.

## Moving from a single OpenSearch node

This is an offline copy through the REST APIs: stop writes, create the indices, copy documents, check, then switch clients. There is no change capture or dual write. Keep OpenSearch untouched until you are satisfied.

### 1. Start Bloodseeker

Follow the [quickstart](../README.md#quickstart-single-node) with a new, empty `path.data`, on a different port or host from OpenSearch. Set `vm.max_map_count` to at least 262144, as for OpenSearch. The examples use:

```sh
export SRC=http://localhost:9200
export DST=http://localhost:9201   # set http.port: 9201 in the Bloodseeker config
```

If either side needs Basic authentication, add `-u user:password` to its `curl` commands and set `SRC_AUTH` / `DST_AUTH` to `user:password` for the copy script. Use TLS when credentials cross a network.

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
import base64, json, os, sys, urllib.error, urllib.request

src, dst, index = sys.argv[1:4]

def send(url, body=None, method=None, kind="application/json"):
    request = urllib.request.Request(url, data=body, method=method, headers={"Content-Type": kind})
    auth = os.environ.get("SRC_AUTH" if url.startswith(src + "/") else "DST_AUTH")
    if auth:
        request.add_header("Authorization", "Basic " + base64.b64encode(auth.encode()).decode())
    return urllib.request.urlopen(request)

def call(url, body, kind="application/json"):
    with send(url, body, kind=kind) as response:
        return json.load(response)

def check_read(page):
    if page.get("timed_out") or page["_shards"]["failed"]:
        sys.exit("incomplete read from the source")

try:
    send(f"{dst}/{index}", method="HEAD").close()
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
