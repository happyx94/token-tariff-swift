# token-tariff-swift

[![CI](https://github.com/happyx94/token-tariff-swift/actions/workflows/ci.yml/badge.svg)](https://github.com/happyx94/token-tariff-swift/actions/workflows/ci.yml)

What did that LLM call cost? Price token usage in Swift with live [models.dev](https://models.dev) data.

Usage trackers and chat apps end up writing the same code: fetch a price list, map whatever model id the API
returned to an entry in it, then work out which tokens were cached, which were reasoning and which were audio,
each spelled differently per provider. `TokenTariff` does that part. It has no dependencies beyond Foundation.

Swift port of the [token-tariff](https://www.npmjs.com/package/token-tariff) npm package, with the same lookup
and cost rules.

```swift
.package(url: "https://github.com/happyx94/token-tariff-swift", from: "0.7.0")
```

Then add `TokenTariff` to your target. Swift 6.0 or later, macOS 13, iOS 16, tvOS 16, watchOS 9, visionOS 1, Linux
or Android.

## Price a call

```swift
import TokenTariff

let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("models-dev.json")
let catalog = try await ModelsDev.load(cacheFile: cache).catalog

// The `usage` object from the API response, as raw JSON bytes.
let usage = try TokenBuckets(usageJSON: usageData)

if let cost = catalog.cost(model: "anthropic/claude-haiku-4.5", usage: usage) {
    // 50 input, 200 output and 5,000 cached tokens:
    print(cost.totalUSD ?? 0)        // 0.00155
    print(cost.cacheReadUSD ?? 0)    // 0.0005
}
```

On Android or Linux pass any writable path as `cacheFile`. `load` keeps a copy of the models.dev data for a day (change it with `maxAge`). When a refresh fails it returns the
old copy with `isStale` set, so an app keeps working offline. Use `ModelsDev.fetch()` for no cache, or
`Catalog(modelsDevJSON:)` with data you got some other way.

## Usage shapes

`TokenBuckets(usageJSON:)` reads these and splits them into input, output, reasoning, cache read, cache write
(with 1h and 12h parts) and audio, so nothing is counted twice:

| Source | Fields |
| --- | --- |
| OpenAI chat completions, DeepSeek, OpenRouter, xAI, Groq, Mistral | `prompt_tokens`, `prompt_tokens_details`, `completion_tokens_details` |
| OpenAI responses, Alibaba DashScope | `input_tokens_details.cached_tokens` (DashScope: `prompt_tokens_details`), `output_tokens_details.reasoning_tokens` |
| OpenAI Realtime and transcription | `input_token_details`, `output_token_details` |
| Anthropic | `cache_read_input_tokens`, `cache_creation_input_tokens`, `cache_creation.ephemeral_1h_input_tokens` |
| Gemini and Vertex | `promptTokenCount`, `thoughtsTokenCount`, `cachedContentTokenCount`, modality details |
| Bedrock Converse | `inputTokens`, `cacheReadInputTokens`, `cacheDetails` |

You can also build one yourself: `TokenBuckets(input: 1200, output: 300, cacheRead: 5000)`. Buckets add with `+`.

## Reported costs

Pass the same usage object to `TokenBuckets` and `ReportedCost` to compare a gateway's figures with your
catalog estimate. For example, a gateway can report zero while your own provider key incurs a charge.

```swift
let usage = Data(#"{"cost":0,"is_byok":true,"cost_details":{"upstream_inference_cost":0.0012}}"#.utf8)
let report = try ReportedCost(usageJSON: usage)
// report?.totalUSD == 0, report?.upstreamUSD == 0.0012, report?.byok == true
```

`marketUSD` reads the market price when supplied. Missing amounts stay nil. If all three amounts are
missing or invalid, the initializer returns nil. These amounts can overlap. Keep them separate from
each other and from `Cost.totalUSD`, which still uses catalog prices.

## Model ids

`catalog.model(_:)` accepts `provider:model`, `provider/model`, bare ids (`gpt-4o` finds OpenAI's, not a
reseller's), dated ids (`claude-haiku-4-5-20251001`), dots or dashes in versions (`claude-haiku-4.5`), Gemini's
`models/` prefix, OpenRouter suffixes (`:nitro`, `:floor`, `:exacto`, `:online`) and Vercel AI Gateway ids. It
returns nil when it can't find the model. A provider-qualified id the provider doesn't list (`azure:gpt-4o`) falls
back to the first-party entry for the same model; use `catalog.model(provider:model:)` when you want only that
provider.

## How costs are worked out

- Prices are USD per million tokens, from models.dev.
- Reasoning tokens use the output price unless the model lists a reasoning price.
- Cache reads and writes use the input price when no cache price is listed.
- Gemini 4 cache writes cost 1.25x the tier's input price when no write price is listed (`google`, plus the models
  Vertex lists a write price for). Batch calls keep the batch input price.
- 1h cache writes (Anthropic) cost 2x input and 12h writes (OpenAI) 2.5x input, unless set in `Pricing`.
- Long-context tiers (like GPT-5.6 above 272K) price the whole call once the prompt passes the threshold.
- Audio uses the audio price when listed. Audio counts are part of input and output, not added to them.
- A field is nil when its price is unknown, and `totalUSD` sums what could be priced.

## Service tiers and fast modes

Some models cost more or less depending on how the call was served: OpenAI priority and flex, Anthropic's fast
mode, Fireworks priority. models.dev lists these as modes, and they're in `model.modes`. Pass the `service_tier`
the provider sent back, or a mode name:

```swift
catalog.cost(model: "openai:gpt-5.5", usage: usage, serviceTier: response.serviceTier)  // "priority" -> fast
catalog.cost(model: "anthropic:claude-opus-5-5", usage: usage, mode: "fast")
```

- `mode` wins over `serviceTier`. A `serviceTier` is matched against each mode's `serviceTier`, then its name.
- "default", "auto", or a tier the model has no mode for, prices at the list price.
- `cost.mode` says which mode the call was priced in.
- Some modes are listed with no price (OpenAI's pro reasoning mode, Bedrock ultrafast). For those you get a `Cost`
  with only `mode` set and `totalUSD` nil, not a list price that would be wrong.
- models.dev lists one price per mode. Past a long-context threshold, the mode price goes up by the same factor as
  the model's own tier price. That's an estimate, since providers don't always publish long-context mode prices.
- Anthropic turns fast mode on with `speed: "fast"`, not a service tier, so pass `mode: "fast"` for those calls.

## Batch API calls

OpenAI's Batch API, Anthropic's Message Batches, Gemini's Batch Mode, Mistral's, Groq's and Scaleway's Batch APIs and
Gemini batch inference on Vertex bill half the list price, as do Claude batch inference on Bedrock and Vertex, Azure
OpenAI's Global and Data Zone Batch and Alibaba Cloud Model Studio's batch inference for some models. xAI's Batch API
takes 20% off some Grok models, and Moonshot's 40% off Kimi K3, K3.1 Pro and the deprecated K2.7 Code and K2.6. Pass `batch: true` for those calls:

```swift
catalog.cost(model: "anthropic:claude-haiku-4.5", usage: usage, batch: true)
```

- OpenAI, Anthropic and Google bill every token in a batch at half the standard price: input, output (thinking
  included), audio, cache reads and writes, and long-context prices.
- Mistral gives batch requests 50% off on every model, so token-tariff halves every Mistral price, cache reads included.
- Groq bills every batch token at half the standard price, and its cache discount doesn't stack with batch: a cached
  token in a batch costs half the input price, not half the cache price.
- xAI takes 20% off every token type (cached and reasoning included) on `grok-4.7`, `grok-4.6`, `grok-4.5`, `grok-4.3`
  and the `grok-4.20-0309` models, long-context rates too. Other xAI models have no batch discount, so they give a
  `Cost` with `batch` set and no total. The list is `ModelInfo.xaiBatchModels`.
- One exception: on Gemini 2.x, `gemini-3-flash-preview` and `gemini-3.1-pro-preview` (and `gemini-pro-latest`), cache
  reads in a batch cost the standard cache price, since Google doesn't stack the two discounts there. Gemini 3.1
  Flash-Lite, 3.5 Flash-Lite, 3.6/3.8 Flash and Gemini 4 halve cache reads too.
- Gemini text models on Vertex (`google-vertex`) follow the same rules as Gemini's own API, with two gaps where
  Vertex's docs don't give a price: a batch call with cache writes (Vertex lists no batch cache write price), and cache
  reads on `gemini-3-flash-preview`, `gemini-3.1-pro-preview`, `gemini-3.1-pro-preview-customtools` and
  `gemini-pro-latest`. Those give a `Cost` with `batch` set and no total. Image, embedding and non-Claude partner
  models on Vertex aren't batch priced here.
- Claude on Bedrock and Vertex: the models in `ModelInfo.bedrockClaudeBatchModels` and
  `ModelInfo.vertexClaudeBatchModels` are halved. Bedrock lists no batch cache prices, so a Bedrock batch call with
  cache tokens gives no total, and so do calls past a long-context tier.
- Azure OpenAI (`azure`): Global Batch and Data Zone Batch cost 50% less than Global Standard, and the Azure retail
  price list has batch meters at half price for the models in `ModelInfo.azureOpenAIBatchModels` (GPT-5: $0.625 input,
  $0.0625 cached, $5 output). GPT-4.1, GPT-4o and older models have no batch cache meter, and GPT-5.4 lists $0.13 for
  cached batch input (not half of $0.25) and no long-context batch meter, so those calls give no total. Pass `region`
  for the Data Zone price, as for standard calls. `apac` is priced for GPT-5.1, the one batch model with an APAC Data
  Zone batch meter (1.2x global: $0.75 input, $0.075 cached, $6 output), and gives no total for the others.
  Other Azure models, such as GPT-5.6, have no batch price.
- Alibaba Cloud Model Studio (`alibaba` for Singapore, `alibaba-cn` for Beijing): batch input and output cost 50% of
  the real-time price for the models in `ModelInfo.alibabaBatchModels`, which differ by region. Batch doesn't support
  context cache, so a batch call with cache tokens gives no total.
- Moonshot (`moonshotai`, `moonshotai-cn`): batch inference costs 60% of the standard price, cache hits and writes
  included, on `kimi-k3` and `kimi-k3.1-pro`, and on the deprecated `kimi-k2.7-code` and `kimi-k2.6`, whose batch
  cache hits follow the listed prices ($0.114 and $0.10) and whose cache writes give no total
  (`ModelInfo.moonshotBatchModels`).
- Scaleway (`scaleway`): Batches API requests are billed 50% off its standard model prices.
- Other providers (non-Claude models on Bedrock, other hosts, gateways) run their own batch products with their own
  prices. For those you get a `Cost` with `batch` set and `totalUSD` nil, not a guess. That holds when an Azure or
  Bedrock id the catalog doesn't list falls back to the first-party entry too, and for a bare Vertex snapshot id like
  `claude-sonnet-4-6@20260101`. Gateway ids like `openai/gpt-4o` are priced as the first party.
- Batch calls run at the standard tier, so a batch call that also asks for a mode or a non-standard service tier
  (`mode: "fast"`, `serviceTier: "flex"`) gives no total either.
- `cost.batch` is true when the call was priced as a batch call. The factors are in `ModelInfo.batchFactors`,
  `ModelInfo.xaiBatchModels`, `ModelInfo.bedrockClaudeBatchModels`, `ModelInfo.vertexClaudeBatchModels`,
  `ModelInfo.azureOpenAIBatchModels`, `ModelInfo.alibabaBatchModels` and `ModelInfo.moonshotBatchModels`.

## Peak hours and regions

Some prices depend on when or where a call ran. DeepSeek charges twice its off-peak price on weekdays from 01:00 to
04:00 and from 06:00 to 10:00 UTC, except on Chinese public holidays. Pass `at` (when the call was made) and `region`
to price those:

```swift
catalog.cost(model: "deepseek:deepseek-flash", usage: usage, at: Date())
// cost.multiplier == 2 at peak hours
catalog.cost(model: "anthropic:claude-sonnet-5-5", usage: usage, region: "us")
```

- Without `at` or `region`, nothing changes: you get the list price, which for DeepSeek is the off-peak rate.
- DeepSeek models get the peak rule with any catalog, including models.dev's v1 API, which has no multipliers. It's
  `PriceMultiplier.deepseekPeak`.
- There is no holiday calendar, so a DeepSeek call at a weekday peak hour on a Chinese public holiday is priced at the
  peak rate. Pass `isHoliday: { country, at in ... }` to say which days are holidays. `country` is `"CN"` for DeepSeek,
  and `at` is the exact call time, so check the date in China's time zone (Asia/Shanghai).
- Other time and region rules (Anthropic's 1.1x for US-only inference, regional endpoint surcharges) come from
  models.dev's v2 API (`cost.multipliers`), when the catalog you decode has them. They're in `pricing.multipliers`.
  Batch and service tier multipliers aren't used, since `batch` and the model's modes price those already.
- Multipliers stack on mode and batch prices. `cost.multiplier` is the total divided by the total without them, set only
  when one changed the cost.

## Context window

```swift
let model = catalog.model("openai:gpt-4o")!
model.remainingContext(usage, reserveOutput: 4096)   // tokens left for the prompt
model.shouldCompact(usage, threshold: 0.8)           // time to trim history?
```

## Notes

Not affiliated with models.dev or any model provider. Prices change; check your bill. Data comes from
[models.dev](https://github.com/anomalyco/models.dev) (MIT).

## License

Apache-2.0. Copyright 2026 Lu Labs (happyx94).
