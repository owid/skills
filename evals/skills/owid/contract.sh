#!/usr/bin/env bash
# Contract tests for the owid skill: do the two public endpoints still behave
# the way SKILL.md and its references say they do? Run via `make test`.
#
# The skill is documentation over live endpoints, so the checks are grouped by
# the reference file that makes each claim. Guard dependent checks on fetch
# succeeding so one dead endpoint does not cascade into a wall of failures.
source "$EVALS_LIB/assert.sh"

API="https://ourworldindata.org/api/search"
GRAPHER="https://ourworldindata.org/grapher"
EXPLORER="https://ourworldindata.org/explorers"

SEARCH_REF="references/search-api.md"
DATA_REF="references/data-api.md"
EMBED_REF="references/embedding.md"

# ---------------------------------------------------------------------------
section "Search API: endpoint and chart-search envelope"
COMMON="$WORK/search-common.json"
if fetch "$API?q=life+expectancy&hitsPerPage=5" "$COMMON"; then
    has_keys "envelope has the documented ChartSearchResponse fields" "$COMMON" "." \
        query results nbHits page nbPages hitsPerPage
    jq_type "results is an array" "$COMMON" '.results' array
    jq_true "a common query returns hits" "$COMMON" '.nbHits > 0'
    jq_true "hitsPerPage caps the result count" "$COMMON" '(.results | length) <= 5'
    jq_eq "page is 0-indexed by default" "$COMMON" '.page' 0
    jq_eq "query is echoed back" "$COMMON" '.query' 'life expectancy'
    none_match "closestMatches is not set on an ordinary response" "$COMMON" '.' 'has("closestMatches")'
fi

section "Search API: pagination and limits"
if fetch "$API?q=energy&hitsPerPage=5&page=1" "$WORK/search-page1.json"; then
    jq_eq "requesting page=1 returns page 1" "$WORK/search-page1.json" '.page' 1
fi
http_status "hitsPerPage above 100 is rejected with 400" "$API?q=energy&hitsPerPage=101" 400
http_status "an unknown type is rejected with 400" "$API?q=energy&type=writing" 400
if fetch "$API?q=energy&resultType=writing&hitsPerPage=3" "$WORK/search-resulttype.json"; then
    # The skill warns that resultType is ignored. If the API ever starts
    # honouring it, that warning becomes wrong.
    jq_true "resultType is ignored: the response is still a chart search" \
        "$WORK/search-resulttype.json" '[.results[].type] | unique | inside(["chart", "explorerView", "multiDimView"])'
    jq_true "an ignored parameter is named in warnings" \
        "$WORK/search-resulttype.json" '.warnings | type == "array" and any(test("resultType"))'
fi

section "Search API: chart hit shape"
BROAD="$WORK/search-broad.json"
if fetch "$API?q=energy&hitsPerPage=50" "$BROAD"; then
    all_match "every hit has url, title, slug and type" "$BROAD" '.results[]' \
        'has("url") and has("title") and has("slug") and has("type")'
    all_match "availableEntities is an array on every hit" "$BROAD" '.results[]' \
        '.availableEntities | type == "array"'
    all_match "availableTabs is an array on every hit" "$BROAD" '.results[]' \
        '.availableTabs | type == "array"'
    all_match "chart urls are absolute ourworldindata.org urls" "$BROAD" '.results[]' \
        '.url | startswith("https://ourworldindata.org/")'
    jq_true "every type is one of the documented values" "$BROAD" \
        '[.results[].type] | unique | inside(["chart", "explorerView", "multiDimView"])'
    all_match "every hit has publishedAt and updatedAt as ISO 8601" "$BROAD" '.results[]' \
        '(.publishedAt | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T")) and (.updatedAt | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T"))'
fi

section "Search API: explorer and multi-dim view hits"
# Which record types a query returns is not stable, so all_match's loud skip
# matters here: a type missing from the sample cannot masquerade as a pass.
NONCHART="$WORK/search-nonchart.json"
if fetch "$API?q=population&hitsPerPage=100" "$NONCHART"; then
    note "types present: $(jq -r '[.results[].type] | group_by(.) | map("\(.[0])=\(length)") | join(" ")' "$NONCHART")"
    jq_true "at least one non-chart record type is represented" "$NONCHART" \
        '[.results[] | select(.type != "chart")] | length > 0'
    all_match "view hits carry queryParams" "$NONCHART" \
        '.results[] | select(.type != "chart")' 'has("queryParams")'
    all_match "view hits carry containerTitle" "$NONCHART" \
        '.results[] | select(.type != "chart")' 'has("containerTitle")'
    all_match "view hit urls already include their query string" "$NONCHART" \
        '.results[] | select(.type != "chart")' '.url | contains("?")'
    none_match "containerTitle is absent on plain chart hits" "$NONCHART" \
        '.results[] | select(.type == "chart")' 'has("containerTitle")'
fi

section "Search API: chart filters"
if fetch "$API?q=life+expectancy&countries=Kenya~Chad&requireAllCountries=true&hitsPerPage=20" "$WORK/search-countries.json"; then
    jq_true "countries + requireAllCountries still returns hits" "$WORK/search-countries.json" '.nbHits > 0'
    all_match "every hit has data for both requested countries" "$WORK/search-countries.json" '.results[]' \
        '(.availableEntities | index("Kenya") != null) and (.availableEntities | index("Chad") != null)'
fi
if fetch "$API?q=deaths&topics=Malaria&hitsPerPage=10" "$WORK/search-topics.json"; then
    jq_true "topics filter returns hits" "$WORK/search-topics.json" '.nbHits > 0'
    note "topics=Malaria top hit: $(jq -r '.results[0].title' "$WORK/search-topics.json")"
fi

section "Search API: what a match is"
# search-api.md: a topic OWID doesn't cover comes back empty, but words that
# match nothing are passed over, so hits don't prove the whole query matched.
EMPTY="$WORK/search-empty.json"
if fetch "$API?q=zzzzqqqx+qwertyuiop&hitsPerPage=5" "$EMPTY"; then
    jq_true "a query matching nothing succeeds rather than erroring" "$EMPTY" '.results | type == "array"'
    jq_eq "a query matching nothing returns no hits" "$EMPTY" '.nbHits' 0
    none_match "closestMatches is not set on an empty response" "$EMPTY" '.' 'has("closestMatches")'
fi
UNCOVERED="$WORK/search-uncovered.json"
if fetch "$API?q=football+scores&hitsPerPage=5" "$UNCOVERED"; then
    jq_eq "a topic OWID doesn't cover returns no hits" "$UNCOVERED" '.nbHits' 0
fi
PARTIAL="$WORK/search-partial.json"
if fetch "$API?q=malaria+zzzzqqqx&hitsPerPage=5" "$PARTIAL"; then
    jq_true "a word matching nothing is passed over: the malaria charts still come back" "$PARTIAL" \
        '.nbHits > 0 and (.results[0].title | test("malaria"; "i"))'
    none_match "closestMatches is not set when a word was passed over" "$PARTIAL" '.' 'has("closestMatches")'
fi

section "Search API: the user's phrasing and typos work"
if fetch "$API?q=people+who+can+read&hitsPerPage=5" "$WORK/search-paraphrase.json"; then
    jq_true "a paraphrase finds the chart: people who can read -> literacy" "$WORK/search-paraphrase.json" \
        '.results[0].title | test("litera"; "i")'
fi
if fetch "$API?q=life+expectncy&hitsPerPage=5" "$WORK/search-typo.json"; then
    jq_true "a typo is tolerated: life expectncy -> life expectancy" "$WORK/search-typo.json" \
        '.results[0].title | test("life expectancy"; "i")'
fi

section "Search API: a country or a year in q filters nothing and drops charts"
# Compare hit counts against the bare query rather than pinning numbers, which drift.
YEAR_BARE="$WORK/search-year-bare.json"
WITH_YEAR="$WORK/search-with-year.json"
if fetch "$API?q=life+expectancy&hitsPerPage=5" "$YEAR_BARE" &&
    fetch "$API?q=life+expectancy+2020&hitsPerPage=5" "$WITH_YEAR"; then
    bare_hits=$(jq -r '.nbHits' "$YEAR_BARE")
    year_hits=$(jq -r '.nbHits' "$WITH_YEAR")
    note "life expectancy: $bare_hits hits; life expectancy 2020: $year_hits hits"
    if [[ "$bare_hits" =~ ^[0-9]+$ && "$year_hits" =~ ^[0-9]+$ ]] && ((year_hits < bare_hits)); then
        _pass "a year in q drops charts rather than filtering to that year"
    else
        _fail "a year in q drops charts rather than filtering to that year" "$year_hits vs $bare_hits"
    fi
fi
BARE="$WORK/search-bare.json"
WITH_COUNTRY="$WORK/search-with-country.json"
if fetch "$API?q=gdp&hitsPerPage=5" "$BARE" &&
    fetch "$API?q=gdp+france&hitsPerPage=5" "$WITH_COUNTRY"; then
    bare_hits=$(jq -r '.nbHits' "$BARE")
    country_hits=$(jq -r '.nbHits' "$WITH_COUNTRY")
    note "gdp: $bare_hits hits; gdp france: $country_hits hits"
    if [[ "$bare_hits" =~ ^[0-9]+$ && "$country_hits" =~ ^[0-9]+$ ]] && ((country_hits * 2 < bare_hits)); then
        _pass "a country in q cuts the hits to under half"
    else
        _fail "a country in q cuts the hits to under half" "$country_hits vs $bare_hits"
    fi
fi

POP_BARE="$WORK/search-pop-bare.json"
POP_COUNTRY="$WORK/search-pop-country.json"
if fetch "$API?q=population&hitsPerPage=3" "$POP_BARE" &&
    fetch "$API?q=population+nigeria&hitsPerPage=3" "$POP_COUNTRY"; then
    pop_top=$(jq -r '.results[0].url' "$POP_BARE")
    note "population top: $pop_top; population nigeria top: $(jq -r '.results[0].url' "$POP_COUNTRY")"
    jq_true "a country in q changes the top chart: population nigeria" "$POP_COUNTRY" \
        "(.results | length) > 0 and \"$pop_top\" != \"null\" and .results[0].url != \"$pop_top\""
fi

section "Search API: with a query, nbHits counts only the ranked results"
RANKED="$WORK/search-ranked.json"
if fetch "$API?q=population&hitsPerPage=20" "$RANKED"; then
    jq_true "a broad query ranks at most 100 results" "$RANKED" '.nbHits <= 100'
    last_page=$(jq -r '.nbPages' "$RANKED")
    if [[ "$last_page" =~ ^[0-9]+$ ]] && fetch "$API?q=population&hitsPerPage=20&page=$last_page" "$WORK/search-past-end.json"; then
        jq_eq "paging past nbPages returns nothing" "$WORK/search-past-end.json" '.results | length' 0
    fi
fi
if fetch "$API?q=&hitsPerPage=5" "$WORK/search-browse.json"; then
    jq_true "without a query, nbHits counts the whole index" "$WORK/search-browse.json" '.nbHits > 1000'
fi
if fetch "$API?q=&hitsPerPage=100&page=10" "$WORK/search-browse-deep.json"; then
    jq_eq "a chart browse pages no further than the 1000th result" "$WORK/search-browse-deep.json" '.results | length' 0
fi
if fetch "$API?q=&type=pages&pageTypes=article,data-insight,topic-page,linear-topic-page,about-page,author,announcement,profile,fragment,homepage,featured-viz&hitsPerPage=100&page=10" "$WORK/search-pages-deep.json"; then
    jq_true "a page browse can hold more than 1000 hits" "$WORK/search-pages-deep.json" '.nbHits > 1000'
    jq_eq "a page browse pages no further than the 1000th result" "$WORK/search-pages-deep.json" '.results | length' 0
fi

section "Search API: page search"
PAGES="$WORK/search-pages.json"
if fetch "$API?q=malaria&type=pages&hitsPerPage=20" "$PAGES"; then
    has_keys "envelope has the documented PageSearchResponse fields" "$PAGES" "." \
        query results nbHits offset length
    all_match "every page hit has title, slug, type and url" "$PAGES" '.results[]' \
        'has("title") and has("slug") and has("type") and has("url")'
    jq_true "the default pageTypes yield only articles and about pages" "$PAGES" \
        '[.results[].type] | unique | inside(["article", "about-page"])'
    all_match "article hits carry authors, date and content" "$PAGES" \
        '.results[] | select(.type == "article")' 'has("authors") and has("date") and has("content")'
fi
if fetch "$API?q=malaria&type=pages&pageTypes=data-insight&hitsPerPage=5" "$WORK/search-insights.json"; then
    jq_true "pageTypes=data-insight returns only data insights" "$WORK/search-insights.json" \
        '(.results | length) > 0 and ([.results[].type] | unique == ["data-insight"])'
fi
# search-api.md: a search for an author's name returns mostly other people's
# pages, so the recipe browses with an empty q and filters on authors instead.
BY_NAME="$WORK/search-author-name.json"
if fetch "$API?q=Hannah+Ritchie&type=pages&pageTypes=article,data-insight&hitsPerPage=100" "$BY_NAME"; then
    note "q=Hannah Ritchie: $(jq -r '[.results[] | select((.authors // []) | index("Hannah Ritchie"))] | length' "$BY_NAME") of $(jq -r '.results | length' "$BY_NAME") hits are hers"
    jq_true "a search for an author's name returns mostly other people's pages" "$BY_NAME" \
        '(.results | length) > 0 and ([.results[] | select((.authors // []) | index("Hannah Ritchie"))] | length) * 2 < (.results | length)'
fi
# The 400 for an unknown pageTypes value lists the valid ones, which makes it
# the authoritative source for the list in the reference.
BADTYPES="$WORK/search-badtypes.json"
http_status "an unknown pageTypes value is rejected with 400" "$API?q=malaria&type=pages&pageTypes=blog" 400 "$BADTYPES"
if [[ -s "$BADTYPES" ]] && jq -e '.error' "$BADTYPES" >/dev/null 2>&1; then
    valid_types=$(jq -r '[.error, .details, .message] | map(strings) | join(" ") | capture("Valid types: (?<t>[^\"]*)").t // "" | split(", ")[]' "$BADTYPES" 2>/dev/null)
    if [[ -n "$valid_types" ]]; then
        note "valid pageTypes per the API: $(printf '%s' "$valid_types" | tr '\n' ' ')"
        missing=""
        while read -r t; do
            [[ -z "$t" ]] && continue
            grep -q "\`$t\`" "$SKILL_DIR/$SEARCH_REF" || missing="$missing $t"
        done <<<"$valid_types"
        if [[ -z "$missing" ]]; then
            _pass "every valid pageTypes value is documented in $SEARCH_REF"
        else
            _fail "every valid pageTypes value is documented in $SEARCH_REF" "missing:$missing"
        fi
    else
        skip "pageTypes list documentation check" "could not parse the valid types out of the error body"
    fi
fi

section "Search API: documentation drift"
observed_tabs=$(jq -r '.results[].availableTabs[]' "$BROAD" "$NONCHART" "$COMMON" 2>/dev/null | sort -u)
doc_table_covers "every observed availableTabs value is in the tab mapping table" "$SEARCH_REF" "$observed_tabs"
note "observed tabs: $(printf '%s' "$observed_tabs" | tr '\n' ' ')"
doc_contains "the reference lists every documented parameter" "$SEARCH_REF" '`pageTypes`'
doc_contains "the reference warns that resultType is not a parameter" "$SEARCH_REF" 'resultType'
doc_contains "the search reference points at /api/search" "$SEARCH_REF" 'ourworldindata\.org/api/search'
doc_contains "the search reference says a topic OWID doesn't cover comes back empty" "$SEARCH_REF" 'comes back empty'
doc_contains "the search reference says unmatched words are passed over" "$SEARCH_REF" 'passed over'
doc_contains "the search reference says nbHits with a query is not a chart count" "$SEARCH_REF" 'is not how many charts OWID has'
doc_contains "the search reference documents the warnings field" "$SEARCH_REF" '`warnings`'
doc_contains "the search reference says the user's phrasing works" "$SEARCH_REF" "user's own phrasing works"
doc_contains "the search reference says typos are tolerated" "$SEARCH_REF" 'typos are tolerated'
doc_contains "the search reference browses pages to list an author's writing" "$SEARCH_REF" 'leave `q` empty'
doc_contains "the search reference says to split a page browse over 1000 hits" "$SEARCH_REF" 'browse one page type at a time'
doc_contains "the search reference says a browse stops at the 1000th result" "$SEARCH_REF" '1000th result'
doc_contains "the search reference says a country in q changes the top chart" "$SEARCH_REF" 'population nigeria'
doc_contains "the search reference says to keep years out of q" "$SEARCH_REF" 'Leave out years'
doc_contains "the search reference says to put countries in countries=" "$SEARCH_REF" 'Put countries in `countries=`'

# ---------------------------------------------------------------------------
section "Chart data API: metadata"
CHART="$GRAPHER/life-expectancy"
PARAMS="useColumnShortNames=true&csvType=filtered&country=USA~GBR&time=2000..2020"
META="$WORK/metadata.json"
if fetch "$CHART.metadata.json?$PARAMS" "$META"; then
    has_keys "top level has chart, columns, dateDownloaded" "$META" "." chart columns dateDownloaded
    jq_type "columns is an object keyed by column name" "$META" '.columns' object
    jq_true "columns is non-empty" "$META" '(.columns | length) > 0'
    jq_true "chart.title is a non-empty string" "$META" '(.chart.title | type == "string") and (.chart.title | length > 0)'
    jq_true "chart.citation is present" "$META" '.chart | has("citation")'
    jq_type "chart.selection is an array" "$META" '.chart.selection' array
    jq_true "dateDownloaded is YYYY-MM-DD" "$META" '.dateDownloaded | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}$")'
    jq_true "activeFilters echoes the query params" "$META" \
        '.activeFilters.country == "USA~GBR" and .activeFilters.time == "2000..2020"'
    all_match "every column has titleShort and titleLong" "$META" '.columns[]' 'has("titleShort") and has("titleLong")'
    all_match "every column has citationShort and citationLong" "$META" '.columns[]' 'has("citationShort") and has("citationLong")'
    all_match "every column has fullMetadata" "$META" '.columns[]' 'has("fullMetadata")'
    all_match "shortName is present when useColumnShortNames=true" "$META" '.columns[]' 'has("shortName")'
    all_match "timespan looks like a year range" "$META" '.columns[] | select(has("timespan"))' \
        '.timespan | test("^-?[0-9]+-[0-9]+$")'
    all_match "descriptionKey is a markdown bulleted string, as documented" "$META" \
        '.columns[] | select(has("descriptionKey"))' '(.descriptionKey | type == "string") and (.descriptionKey | test("^- "))'
    # data-api.md lists the values `type` takes. A sample of 163 charts produced
    # only these; a new one appearing means the documented list has gone stale.
    all_match "column type is one of the documented values" "$META" \
        '.columns[] | select(has("type"))' \
        '.type as $t | ["Numeric","Integer","String","NumberOrString","Ordinal","Continent","SeriesAnnotation","Year"] | index($t) != null'
    note "columns: $(jq -r '.columns | keys | join(", ")' "$META")"
fi

section "Chart data API: CSV with the recommended parameters"
CSV_SHORT="$WORK/data-shortnames.csv"
if fetch "$CHART.csv?$PARAMS" "$CSV_SHORT"; then
    csv_min_rows "the csv has data rows" "$CSV_SHORT" 1
    csv_has_columns "the documented entity, code and year columns exist" "$CSV_SHORT" entity code year
    csv_header "useColumnShortNames=true lowercases the first three headers" "$CSV_SHORT" "entity,code,year"
    csv_column_set "the country filter is respected" "$CSV_SHORT" code "GBR USA"
    csv_column_range "the time filter is respected" "$CSV_SHORT" year 2000 2020
    data_columns=$(head -1 "$CSV_SHORT" | cut -d, -f4-)
    ok "short column names contain no spaces" test "$data_columns" = "${data_columns// /}"
fi

CSV_PLAIN="$WORK/data-plain.csv"
if fetch "$CHART.csv?csvType=filtered&country=USA&time=2020" "$CSV_PLAIN"; then
    csv_header "without useColumnShortNames the header is Entity,Code,Year" "$CSV_PLAIN" "Entity,Code,Year"
    csv_column_set "a single-country filter works without a tilde" "$CSV_PLAIN" Code "USA"
fi

section "Chart data API: filters, time keywords and csvType"
if fetch "$CHART.csv?csvType=filtered&useColumnShortNames=true&country=USA&time=earliest..latest" "$WORK/data-earliest-latest.csv"; then
    csv_min_rows "time=earliest..latest returns many years" "$WORK/data-earliest-latest.csv" 50
fi
if fetch "$CHART.csv?csvType=filtered&useColumnShortNames=true&country=USA&time=latest" "$WORK/data-latest.csv"; then
    csv_min_rows "time=latest returns a row" "$WORK/data-latest.csv" 1
    ok "time=latest returns a single year" test "$(csv_column "$WORK/data-latest.csv" year | sort -u | wc -l | tr -d ' ')" = "1"
fi
FULL="$WORK/data-full.csv"
if fetch "$CHART.csv?country=USA&time=2020" "$FULL"; then
    # The reference says country/time only apply with csvType=filtered.
    ok "without csvType=filtered the filters are ignored and the full data comes back" \
        test "$(csv_column "$FULL" Code | sort -u | wc -l | tr -d ' ')" -gt 100
fi
if fetch "$GRAPHER/population.csv?csvType=filtered&time=2020" "$WORK/population-default.csv"; then
    # SKILL.md's first trap: filtered + no country = the chart's default selection.
    ok "csvType=filtered without country= returns the default selection, not all countries" \
        test "$(csv_column "$WORK/population-default.csv" Code | grep -cv '^OWID_')" = "0"
    ok "World is coded OWID_WRL as documented" test -n "$(csv_column "$WORK/population-default.csv" Code | grep -x 'OWID_WRL')"
    note "default selection: $(csv_column "$WORK/population-default.csv" Entity | sort | tr '\n' ' ')"
fi

section "Chart data API: map-default charts need tab= for country filters"
# This is a multi-dimensional chart whose default view is a map. The slug may
# be renamed one day, in which case skip rather than fail: the claim is about
# map-default charts in general, not about this slug.
MDIM="$GRAPHER/religious-composition"
MDIM_PARAMS="indicator=share&religion=any_religion&csvType=filtered&country=USA~GBR&time=2020"
code=$(status_of "$MDIM.csv?$MDIM_PARAMS" "$WORK/mdim-notab.csv")
if [[ "$code" == "200" ]]; then
    ok "on a map-default chart, country= alone is ignored (many rows come back)" \
        test "$(csv_column "$WORK/mdim-notab.csv" Code | sort -u | wc -l | tr -d ' ')" -gt 10
    if fetch "$MDIM.csv?$MDIM_PARAMS&tab=chart" "$WORK/mdim-tab.csv"; then
        csv_column_set "adding tab=chart makes the country filter apply" "$WORK/mdim-tab.csv" Code "GBR USA"
    fi
    if fetch "$MDIM.metadata.json?indicator=share&religion=any_religion" "$WORK/mdim-metadata.json"; then
        jq_true "multi-dim metadata still has column titles even when chart.title is null" \
            "$WORK/mdim-metadata.json" '[.columns[] | .titleShort] | all(type == "string")'
    fi
else
    skip "map-default chart checks" "$MDIM returned HTTP $code; pick another map-default chart"
fi

section "Chart data API: the server-filtered request for agents that cannot run code"
# data-api.md gives this exact URL as the one to read when the agent can only
# read a response, so it has to come back as the few rows it promises, and the
# same request without tab=chart has to show the trap it warns about.
GDP="$GRAPHER/gdp-per-capita-worldbank.csv"
GDP_PARAMS="csvType=filtered&useColumnShortNames=true&tab=chart&country=KEN&time=2020..2024"
doc_contains "data-api.md gives the server-filtered request" "$DATA_REF" "gdp-per-capita-worldbank\.csv\?$GDP_PARAMS"
if fetch "$GDP?$GDP_PARAMS" "$WORK/gdp-ken.csv"; then
    csv_column_set "the documented request returns Kenya only" "$WORK/gdp-ken.csv" code "KEN"
    csv_column_set "the documented request returns 2020 to 2024 only" "$WORK/gdp-ken.csv" year "2020 2021 2022 2023 2024"
fi
if fetch "$GDP?${GDP_PARAMS/&tab=chart/}" "$WORK/gdp-notab.csv"; then
    ok "without tab=chart the same request returns every country, as the doc says" \
        test "$(csv_column "$WORK/gdp-notab.csv" code | sort -u | wc -l | tr -d ' ')" -gt 100
fi

section "Behaviour evals: pinned figures still match the data"
# answers-with-latest-year grades the reported figure with a pinned regex.
# Checking it against the live CSV makes a data revision fail here, loudly,
# instead of quietly failing every behaviour run.
SOM_URL="$GRAPHER/number-of-child-deaths-igme.csv?csvType=filtered&useColumnShortNames=true&tab=chart&country=SOM&time=2024"
if fetch "$SOM_URL" "$WORK/child-som.csv"; then
    som_value=$(tail -n 1 "$WORK/child-som.csv" | awk -F, '{print $NF}')
    value_pattern=$(sed -n "s/^pattern: '\(.*\)'$/\1/p" "$EVAL_DIR/answers-with-latest-year/graders/reports-the-value.md")
    note "Somalia under-five deaths, 2024: $som_value"
    if [[ -n "$value_pattern" ]] && printf '%s' "$som_value" | grep -Eq "^($value_pattern)$"; then
        _pass "the reports-the-value grader matches the live figure"
    else
        _fail "the reports-the-value grader matches the live figure" \
            "live value is $som_value; update the pattern in answers-with-latest-year/graders/reports-the-value.md (now '$value_pattern')"
    fi
fi

section "Chart data API: daily charts, projections, explorers"
if fetch "$GRAPHER/daily-cases-covid-region.csv?csvType=filtered&time=2021-01-01..2021-01-31" "$WORK/daily.csv"; then
    csv_has_columns "the third column is Day rather than Year" "$WORK/daily.csv" day
    csv_column_matches "Day values are YYYY-MM-DD" "$WORK/daily.csv" day '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
fi
# The references say estimates and projections arrive as separate columns, each
# populated only for its own years.
if fetch "$GRAPHER/population-with-un-projections.csv?csvType=filtered&useColumnShortNames=true&country=USA&time=2020..2030" "$WORK/projections.csv"; then
    projected_col=$(head -1 "$WORK/projections.csv" | tr ',' '\n' | grep -i 'projected' | head -1)
    estimates_col=$(head -1 "$WORK/projections.csv" | tr ',' '\n' | grep -i 'estimates' | head -1)
    if [[ -n "$projected_col" && -n "$estimates_col" ]]; then
        _pass "projections and estimates are separate columns"
        ok "no year has both an estimate and a projection" \
            test "$(awk -F, 'NR>1 && $4 != "" && $5 != ""' "$WORK/projections.csv" | wc -l | tr -d ' ')" = "0"
    else
        skip "projection column check" "header no longer has separate estimates/projected columns: $(head -1 "$WORK/projections.csv")"
    fi
fi
EXPLORER_VIEW="$EXPLORER/population-and-demography"
EXPLORER_PARAMS="indicator=Population&Sex=Both+sexes&Age=Total&Projection+scenario=None"
if fetch "$EXPLORER_VIEW.csv?$EXPLORER_PARAMS&csvType=filtered&country=USA&time=2020" "$WORK/explorer.csv"; then
    csv_has_columns "explorer views download as CSV with the same columns" "$WORK/explorer.csv" Entity Code Year
    csv_column_set "explorer country filter is respected" "$WORK/explorer.csv" Code "USA"
fi
http_status "explorer views have metadata too" "$EXPLORER_VIEW.metadata.json?$EXPLORER_PARAMS" 200

section "Chart data API: the other suffixes"
content_type ".png returns an image" "$CHART.png?country=USA~GBR&time=2000..2020" '^image/png'
content_type ".png honours imType=square" "$CHART.png?imType=square&country=USA" '^image/png'
# embedding.md says a PNG is 850x600 by default, that one dimension implies the
# other, and that giving both returns exactly that box.
if fetch "$CHART.png" "$WORK/img-default.png" &&
    fetch "$CHART.png?imWidth=1600&imHeight=900" "$WORK/img-box.png"; then
    ok "a PNG is 850x600 by default" \
        sh -c 'file -b "$1" | grep -q "850 x 600"' _ "$WORK/img-default.png"
    ok "imWidth and imHeight together give that exact box" \
        sh -c 'file -b "$1" | grep -qE "160[0-9] x 90[0-9]"' _ "$WORK/img-box.png"
fi
content_type ".svg returns an svg" "$CHART.svg?tab=map&time=2020" '^image/svg'
content_type ".readme.md returns markdown" "$CHART.readme.md" '^text/markdown'
content_type ".zip returns an archive" "$CHART.zip?csvType=filtered&country=USA" '^application/zip'
if fetch "$CHART.config.json" "$WORK/grapher-config.json"; then
    has_keys ".config.json is a grapher config with slug and title" "$WORK/grapher-config.json" "." slug title
fi

section "Chart data API: filters are silently ignored without csvType=filtered"
# data-api.md's first trap: country= and time= are not rejected without
# csvType=filtered, they are ignored. If the API ever starts honouring them,
# or starts rejecting them, the trap is wrong either way.
if fetch "$CHART.csv?country=USA~GBR" "$WORK/unfiltered.csv"; then
    csv_min_rows "country= without csvType=filtered returns far more than two countries" \
        "$WORK/unfiltered.csv" 1000
fi
if fetch "$CHART.csv?csvType=filtered&country=USA~GBR" "$WORK/filtered.csv"; then
    csv_column_set "country= with csvType=filtered returns exactly those two" \
        "$WORK/filtered.csv" Code "USA GBR"
fi
if fetch "$CHART.csv?csvType=filtered&country=USA~GBR&tab=table" "$WORK/tabtable.csv"; then
    csv_min_rows "tab=table undoes the country filter" "$WORK/tabtable.csv" 1000
fi
# tab= is documented as filtered-only too: with csvType=full it changes nothing,
# on a line-default chart and on a map-default one alike.
if fetch "$CHART.csv?csvType=full" "$WORK/full-notab.csv" &&
    fetch "$CHART.csv?csvType=full&tab=map" "$WORK/full-tabmap.csv"; then
    ok "tab= does nothing with csvType=full" \
        test "$(wc -l < "$WORK/full-notab.csv")" = "$(wc -l < "$WORK/full-tabmap.csv")"
fi

# data-api.md warns that the suffix goes before the query string. Appending it
# after one returns the chart page with a 200, which is why the warning exists.
content_type "a suffix appended after the query string returns the page, not JSON" \
    "$GRAPHER/religious-composition?indicator=share.metadata.json" '^text/html'

section "Chart data API: multi-dimensional chart dimensions"
# data-api.md tells agents to copy dimension parameters from the chart URL
# and warns how each way of getting them wrong behaves.
MDIM="$GRAPHER/religious-composition"
MDIM_VIEW="csvType=filtered&tab=chart&country=USA&time=2020"
if fetch "$MDIM.csv?$MDIM_VIEW&religion=christians&indicator=share&useColumnShortNames=true" "$WORK/mdim.csv"; then
    csv_has_columns "a complete dimension set selects that view" \
        "$WORK/mdim.csv" entity code year share__religion_christians
fi
if fetch "$MDIM.csv?$MDIM_VIEW&indicator=count_unrounded&useColumnShortNames=true" "$WORK/mdim-partial.csv"; then
    # A dimension left out takes the default view's value (religion=any_religion).
    csv_has_columns "a partial dimension set fills the rest from the default view" \
        "$WORK/mdim-partial.csv" entity code year count_unrounded__religion_any_religion
fi
http_status "an unknown dimension value is a 404" \
    "$MDIM.csv?$MDIM_VIEW&religion=not_a_religion&indicator=share" 404
http_status "dimension values are case-sensitive" \
    "$MDIM.csv?$MDIM_VIEW&religion=Christians&indicator=share" 404
if fetch "$MDIM.csv?$MDIM_VIEW&metric=share" "$WORK/mdim-badname.csv"; then
    # The dangerous case: an unknown parameter NAME is ignored, so you get 200
    # and the default view rather than an error.
    csv_header "an unknown dimension name is ignored and returns the default view" \
        "$WORK/mdim-badname.csv" 'Entity,Code,Year,Share of the population who are religious'
fi
http_status "multi-dimensional charts have no .config.json" "$MDIM.config.json" 404
doc_contains "data-api.md says only a wrong dimension value fails" "$DATA_REF" 'only a wrong value fails'
doc_contains "data-api.md says a missing dimension takes the default view's value" "$DATA_REF" "takes the default view's value"

section "Chart data API: explorer dimensions change the numbers"
EXPLORER_DIMS="indicator=Population&Age=Total&Projection+scenario=None"
EXPLORER_WHERE="csvType=filtered&country=USA&time=2020"
if fetch "$EXPLORER/population-and-demography.csv?$EXPLORER_DIMS&Sex=Male&$EXPLORER_WHERE" "$WORK/exp-male.csv" \
   && fetch "$EXPLORER/population-and-demography.csv?$EXPLORER_DIMS&Sex=Female&$EXPLORER_WHERE" "$WORK/exp-female.csv"; then
    ok "explorer dimension parameters change the data" \
        test "$(tail -1 "$WORK/exp-male.csv")" != "$(tail -1 "$WORK/exp-female.csv")"
fi

section "Chart data API: documentation drift"
doc_contains "the reference documents the .metadata.json suffix" "$DATA_REF" '\.metadata\.json'
doc_contains "the embedding reference documents image sizing" "$EMBED_REF" '`imWidth`'
doc_contains "the embedding reference documents the square size" "$EMBED_REF" '`imSquareSize`'
doc_contains "the reference documents the map-default trap" "$DATA_REF" 'tab=chart'
doc_contains "the data reference documents the recommended base parameters" "$DATA_REF" 'csvType=filtered&useColumnShortNames=true'
# SKILL.md is a routing file now: its whole job is to link the three references.
for ref in search-api data-api embedding; do
    skill_md_contains "SKILL.md links references/$ref.md" "references/$ref\.md"
done
skill_md_contains "SKILL.md carries the User-Agent header" 'owid-skills/1\.0 \(\+https://github\.com/owid/skills\)'
doc_contains "the embedding reference carries the iframe snippet" "$EMBED_REF" '<iframe src="https://ourworldindata\.org/grapher/'

# ---------------------------------------------------------------------------
section "Data format: the shapes the Code column comes in"
# data-api.md says Code is ISO alpha-3 for countries, <BODY>_ for a region under
# somebody's scheme, and often empty. The prefix list is deliberately open: a
# sample of 163 charts turned up OWID_, UN_, UNSDG_, WB_, WHO_ and PEW_, and the
# region-definitions page names more schemes than that. So the shape is checked,
# not a fixed set of prefixes.
if fetch "$GRAPHER/share-of-population-in-extreme-poverty.csv?csvType=full" "$WORK/codes.csv"; then
    csv_column_matches "every Code is ISO alpha-3, a PREFIX_ code, or empty" \
        "$WORK/codes.csv" Code '^([A-Z]{3}|[A-Z]+_[A-Z0-9_]+)?$'
    for prefix in OWID_ WB_; do
        ok "the Code column carries $prefix codes" \
            grep -q ",$prefix" "$WORK/codes.csv"
    done
    ok "some entities have an empty Code" \
        grep -qE '^[^,]+,,' "$WORK/codes.csv"
fi
# UN regions are only on charts that show them; population is one.
if fetch "$GRAPHER/population.csv?csvType=full" "$WORK/codes-un.csv"; then
    ok "the Code column carries UN_ codes" \
        grep -q ",UN_" "$WORK/codes-un.csv"
fi
# A chart from a different corner of the catalogue, carrying other families.
if fetch "$GRAPHER/cross-country-literacy-rates.csv?csvType=full" "$WORK/codes2.csv"; then
    csv_column_matches "the same shape holds on an unrelated chart" \
        "$WORK/codes2.csv" Code '^([A-Z]{3}|[A-Z]+_[A-Z0-9_]+)?$'
fi
doc_contains "data-api.md documents the OWID_ code family" "$DATA_REF" 'OWID_WRL'
doc_contains "data-api.md keeps the prefix list open" "$DATA_REF" 'not the whole list'
doc_contains "data-api.md warns that codes can be empty" "$DATA_REF" '\*\*Empty\*\*'

section "Data format: entity names and codes line up across charts"
# data-api.md promises a name always maps to the same code in every chart, which
# is what makes joining two OWID charts on Code safe.
JOIN_PARAMS="csvType=filtered&country=USA~GBR~CHN&time=2020"
if fetch "$GRAPHER/annual-co2-emissions-per-country.csv?$JOIN_PARAMS" "$WORK/co2.csv" &&
    fetch "$GRAPHER/population.csv?$JOIN_PARAMS" "$WORK/pop.csv"; then
    csv_column_set "the emissions file holds the three ISO codes" "$WORK/co2.csv" Code "CHN GBR USA"
    csv_column_set "the population file holds the same three ISO codes" "$WORK/pop.csv" Code "CHN GBR USA"
    ok "the same codes carry the same entity names in both charts" \
        test "$(cut -d, -f1,2 "$WORK/co2.csv" | sort -u)" = "$(cut -d, -f1,2 "$WORK/pop.csv" | sort -u)"
fi
doc_contains "data-api.md tells agents to join on Code and Year" "$DATA_REF" 'Join on `Code` and `Year`'

section "Data format: sub-annual charts"
# data-api.md documents a Month column, an empty timespan on sub-annual charts,
# and time= needing full dates there. Each is checked against a real chart.
if fetch "$GRAPHER/global-co2-concentration.csv?csvType=filtered&country=OWID_WRL" "$WORK/monthly.csv"; then
    csv_has_columns "monthly charts carry a Month column" "$WORK/monthly.csv" Entity Code Month
    ok "Month values are YYYY-MM" \
        grep -qE '^World,OWID_WRL,[0-9]{4}-[0-9]{2},' "$WORK/monthly.csv"
fi
if fetch "$GRAPHER/monthly-temperature-anomalies.metadata.json" "$WORK/subannual.json"; then
    all_match "timespan is present but empty on a sub-annual chart" "$WORK/subannual.json" \
        '.columns[]' 'has("timespan") and (.timespan == "")'
fi
DAILY="$GRAPHER/daily-cases-covid-region.csv?csvType=filtered&country=OWID_WRL"
if fetch "$DAILY&time=2020-05-01..2020-05-03" "$WORK/daily-dates.csv"; then
    csv_column_set "full dates filter a Day chart" "$WORK/daily-dates.csv" Day \
        "2020-05-01 2020-05-02 2020-05-03"
fi
if fetch "$DAILY&time=2020" "$WORK/daily-bare.csv"; then
    # A bare number is read as a day offset, not a year. The origin is not
    # documented anywhere, so assert only what the skill claims: asking for
    # "2020" on a Day chart does not give you the year 2020.
    ok "a bare number in time= is not read as a year" \
        test -z "$(csv_column "$WORK/daily-bare.csv" Day | grep '^2020-')"
fi

section "Data format: text encoding"
# data-api.md says the metadata carries real non-ASCII but CSV entity names do not.
if fetch "$GRAPHER/child-mortality.metadata.json" "$WORK/encoding.json"; then
    ok "the metadata contains non-ASCII characters" \
        test "$(LC_ALL=C tr -d '\0-\177' < "$WORK/encoding.json" | wc -c | tr -d ' ')" -gt 0
fi
if fetch "$GRAPHER/life-expectancy.csv?csvType=filtered&country=CIV~CUW&time=2020" "$WORK/accents.csv"; then
    ok "the CSV holds no non-ASCII bytes at all" \
        test "$(LC_ALL=C tr -d '\0-\177' < "$WORK/accents.csv" | wc -c | tr -d ' ')" = "0"
    ok "Cote d'Ivoire comes back unaccented" grep -q "Cote d" "$WORK/accents.csv"
    ok "Curacao comes back unaccented" grep -q "Curacao" "$WORK/accents.csv"
fi

# ---------------------------------------------------------------------------
section "Usage tag: utm_source is ignored by the endpoints"
# SKILL.md tells agents to append utm_source=owid-skills to every URL, on the
# promise that the servers ignore it. If an endpoint ever starts rejecting or
# varying on unknown parameters, that instruction breaks every request.
skill_md_contains "SKILL.md carries the utm_source tag" 'utm_source=owid-skills'
TAG_CSV="$GRAPHER/life-expectancy.csv?csvType=filtered&country=DEU~FRA&useColumnShortNames=true"
if fetch "$TAG_CSV" "$WORK/tag-plain.csv" && fetch "$TAG_CSV&utm_source=owid-skills" "$WORK/tag-tagged.csv"; then
    ok "a chart CSV is byte-identical with the tag" cmp "$WORK/tag-plain.csv" "$WORK/tag-tagged.csv"
fi
if fetch "$GRAPHER/life-expectancy.metadata.json" "$WORK/tag-plain-meta.json" &&
    fetch "$GRAPHER/life-expectancy.metadata.json?utm_source=owid-skills" "$WORK/tag-tagged-meta.json"; then
    # Any query string makes the metadata echo itself: chart.originalChartUrl
    # gains the tag and an empty activeFilters appears. The data and its
    # description must not change.
    META_SAME='del(.activeFilters, .chart.originalChartUrl)'
    ok "chart metadata is identical with the tag, bar the echoed URL" \
        cmp <(jq -S "$META_SAME" "$WORK/tag-plain-meta.json") <(jq -S "$META_SAME" "$WORK/tag-tagged-meta.json")
fi
if fetch "$API?q=life+expectancy&hitsPerPage=5" "$WORK/tag-plain-search.json" &&
    fetch "$API?q=life+expectancy&hitsPerPage=5&utm_source=owid-skills" "$WORK/tag-tagged-search.json"; then
    jq_eq "search returns the same hits with the tag" "$WORK/tag-tagged-search.json" \
        '[.results[].slug] | join(",")' "$(jq -r '[.results[].slug] | join(",")' "$WORK/tag-plain-search.json")"
    none_match "search does not warn about the tag" "$WORK/tag-tagged-search.json" '.' 'has("warnings")'
fi

finish
