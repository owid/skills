# Search API

`GET https://ourworldindata.org/api/search` is the search behind the search box on ourworldindata.org. It covers **charts** (including individual explorer views and multi-dimensional chart views) and **pages** (articles, data insights, topic pages, and a few other page types). No authentication. Responses are JSON.

## How a request is built

Everything is a query string on that one URL. `type` chooses which of the two
searches you get, and the two return different shapes, so decide that first.

The search matches meaning as well as words, so the user's own phrasing works ("people who can read" finds the literacy charts) and typos are tolerated. Results come back ranked by relevance, and the right chart is almost always on the first page; if the top hits are wrong, change a term rather than paging deeper.

Put the indicator in `q` and nothing else. A country or a year there filters nothing, since charts cover many of both; it lowers how well charts score, which worsens the ranking and drops the charts that score low (`gdp france` returns a tenth of the charts `gdp` does, and `population nigeria` no longer puts the `population` chart first).

- **Put countries in `countries=`**, which filters without touching the ranking.
- **Leave out years.** Pick them with `time=` on the data endpoint.

## Parameters

| Parameter | Applies to | Values | Default | Notes |
|---|---|---|---|---|
| `q` | both | free text | `""` | Matches meaning as well as words. An empty query returns a browse list in the index's own order, which is not documented — do not describe it to the user as the most popular charts. |
| `type` | both | `charts`, `pages` | `charts` | Anything else is a 400. Note: `resultType` is **not** a parameter here. It is ignored, and `warnings` in the response names it and points you to `type`. |
| `page` | both | 0..1000 | `0` | 0-indexed. Results stop at the 1000th (`page` × `hitsPerPage`), so later pages are empty. |
| `hitsPerPage` | both | 1..100 | `20` | Over 100 is a 400. |
| `countries` | charts | entity names joined with `~` | | Keep only charts with data for these countries, e.g. `countries=Kenya~Chad`. It removes hits, it does not reorder them. Names as OWID spells them, **not** ISO codes — a code or a misspelling gives a 200 with `nbHits: 0`, which looks exactly like "no chart covers this"; check the spelling against `availableEntities` on an unfiltered search. Note this is `countries` here and `country` on the data endpoint, which does take codes. |
| `requireAllCountries` | charts | `true`, `false` | `false` | With `countries`, keep only charts that have data for **all** of them. |
| `topics` | charts | one topic name | | Restrict to a topic, e.g. `topics=Malaria`. One topic only: a comma or `~` separated list is a 400. An unknown topic is also a 400, and the error message lists every valid topic, which is the quickest way to get that list. |
| `pageTypes` | pages | comma-separated list | `article,about-page` | Valid: `article`, `data-insight`, `topic-page`, `linear-topic-page`, `about-page`, `author`, `announcement`, `profile`, `fragment`, `homepage`, `featured-viz`. An unknown value is a 400 whose message lists the valid ones. |

## What a chart search returns

The envelope holds `query`, `results`, `nbHits`, `page`, `nbPages` and
`hitsPerPage`, plus `warnings` when the request carried a parameter the API does
not read.

Each hit:

| Field | Holds |
|---|---|
| `type` | `chart`, `explorerView` or `multiDimView`. The last two are single views inside a larger thing, and they are ordinary hits you can use directly. |
| `title` | The chart's title. |
| `slug` | The chart's slug. On an `explorerView` or `multiDimView` it names the explorer or multi-dimensional chart, not a `/grapher/` chart, so building `/grapher/<slug>` from it gives a 404. Use `url`. |
| `url` | Absolute. On an explorer or multi-dim view it already carries the query string that selects that view, so use it as it is. |
| `subtitle` | The chart's subtitle. Often absent — including on `life-expectancy`, the top hit of the first recipe below. |
| `variantName` | Which version of an indicator this chart uses, e.g. `World Bank, constant international-$`. Present on every hit, but an **empty string** when the chart has only one version — test the value, not the key. |
| `availableEntities` | Every country and region the chart has data for. This is long — hundreds of strings per hit — and it is the reason a search response is large. |
| `availableTabs` | Which views the chart supports. See [Choosing a chart view](#choosing-a-chart-view). |
| `publishedAt`, `updatedAt` | ISO 8601 timestamps. |
| `queryParams` | The query string that selects this view. Only on `explorerView` and `multiDimView`. |
| `containerTitle` | The explorer or multi-dimensional chart the view belongs to. Only on `explorerView` and `multiDimView`, and worth showing the user when several views of one explorer come back together. |

When several charts fit, tell the user the top few titles and subtitles, and
either pick one and say why, or ask which they meant.

Once you have the chart, the answer to "find me a chart on X" is the chart: its
title, what it shows, and a link to it. Do not go on to download the data or an
image unless the user asked for those, or said where they are going.

## What a page search returns

A different envelope: `query`, `results`, `nbHits`, and then `offset` and
`length` where the chart search has `page` and `nbPages`. There is no `nbPages`
to page against, so keep going until `offset + length >= nbHits`.
`warnings` appears here too.

Each hit:

| Field | Holds |
|---|---|
| `type` | One of the `pageTypes` values: `article`, `data-insight`, `topic-page`, `linear-topic-page`, `about-page`, `author`, `announcement`, `profile`, `fragment`, `homepage`, `featured-viz`. |
| `title` | The page title. |
| `slug` | The page slug. |
| `url` | Absolute. |
| `content` | An excerpt of the body: at most about 1,000 characters, usually 100 to 170 words, and not always from the opening. Fetch the page itself for the full text. |
| `authors` | Names, as written on the page. |
| `date` | Publication date, ISO 8601. Results are not sorted by it, so sort them yourself if you want newest first. |
| `modifiedDate` | ISO 8601. |
| `thumbnailUrl` | The page's image. |

## Recipes

Top 5 charts. Each result has `title`, `url` and `availableTabs`, and usually a `subtitle`:

```
https://ourworldindata.org/api/search?q=life+expectancy&hitsPerPage=5
```

Only charts with data for two given countries:

```
https://ourworldindata.org/api/search?q=electricity+access&countries=Nigeria~Ghana&requireAllCountries=true&hitsPerPage=5
```

Articles and data insights on a topic. Sort the results by `date` yourself for
newest first:

```
https://ourworldindata.org/api/search?q=malaria&type=pages&pageTypes=article,data-insight&hitsPerPage=20
```

Recent writing by one author. There is no author filter and no date sort, and searching for the author's name finds pages about what the name suggests, not pages by that person (`q=Hannah+Ritchie` returns mostly other people's pages). Browse instead: leave `q` empty, name the page types you want, page through every hit until `offset + length >= nbHits`, keep the results whose `authors` array contains the name, and sort those by `date`. A browse pages no further than the 1000th result, so if `nbHits` is over 1000, browse one page type at a time:

```
https://ourworldindata.org/api/search?q=&type=pages&pageTypes=article,data-insight&hitsPerPage=100&page=0
```

The topic page for a subject:

```
https://ourworldindata.org/api/search?q=malaria&type=pages&pageTypes=topic-page,linear-topic-page&hitsPerPage=3
```

## Finding a page you already have

There is no per-article JSON endpoint. To get an article's title, authors,
date and an excerpt, search for it: `q=<words from the slug or title>&type=pages`
and match on `.url` (drop the `pageTypes` default if it might be a data insight
or topic page). For the full text, fetch the HTML page itself. Articles embed
charts as `/grapher/<slug>` links, which you can then treat as charts.

## Choosing a chart view

`availableTabs` says which views a chart supports. Append `?tab=` with the value
below; a name not in this table is not embeddable that way.

| `availableTabs` | `tab=` |
|---|---|
| `LineChart` | `line` |
| `WorldMap` | `map` |
| `Table` | `table` |
| `DiscreteBar` | `discrete-bar` |
| `SlopeChart` | `slope` |
| `Marimekko` | `marimekko` |
| `ScatterPlot` | `scatter` |
| `StackedArea` | `stacked-area` |
| `StackedBar` | `stacked-bar` |
| `StackedDiscreteBar` | `stacked-discrete-bar` |
| `Dumbbell` | `dumbbell` |
| `Swimlane` | `swimlane` |

Other view parameters (`country=USA~GBR`, `time=2000..2020`, `time=2015`) can be
appended too. Images and embeds honour them as they stand; on the `.csv` endpoint
they do nothing unless you also pass `csvType=filtered`, and even then many charts
ignore `country=` — see [data-api.md](data-api.md).

## Silent failures

**A non-empty response is not a match.** A query on something OWID doesn't cover comes back empty (a chart search for "football scores" returns nothing). But words that match nothing are passed over rather than rejected (`malaria zzzzqqqx` returns the malaria charts), so hits don't prove every part of the question was understood. Judge the titles.

**With a query, `nbHits` is not how many charts OWID has.** A search ranks at most 100 results and keeps those that score well against the best one, and `nbHits` counts only those, so do not tell the user "OWID has 85 charts on GDP". Paging past `nbPages` returns nothing more. Without a query, `nbHits` counts the whole index, though paging stops at the 1000th result.

**A misspelt parameter is ignored, not rejected.** A parameter the API does not
read still gets a 200, with that parameter dropped, so `topic=Malaria` for
`topics=Malaria` quietly searches every topic. Such a response carries
`warnings`, an array of strings naming what was ignored and listing the valid
parameters; check for it whenever a filter seems to have done nothing. `utm_*`
tags are ignored without a warning, so the tag from the skill's instructions
never shows up there.
