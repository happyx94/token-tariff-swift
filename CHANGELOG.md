# Changelog

## Unreleased

- Gemini 4 cache writes cost 1.25x the input price. From 2027-01-12 Google bills cache writes on all Gemini 4 models on
  the Gemini API at 1.25x the service tier's base input rate (pricing and context caching pages, read 2026-12-31).
  Until then they cost the input price. This applies to Gemini 4 models on `google`, in every service tier, and to
  Neon, Hydrogen, Helium and Titanium on `google-vertex`, where Vertex lists the same write price from the same date. Carbon and Argon on Vertex list no write price and keep the input price. Batch calls are left out,
  since Google's batch jobs keep free implicit caching with no write charge for now. A write price listed in the data
  still wins. Same as token-tariff on npm.
- Tests: 39 usage examples from 11 providers' docs, checked against the buckets `TokenBuckets` reads. Tests ported
  from token-tariff#18 by @am2rican5. All 39 match the TypeScript results.

## 0.7.2

- Azure: batch calls on GPT-5.1 with `region: "apac"` now get a total. The Azure retail price list (read 2027-01-02)
  has APAC Data Zone batch meters for GPT-5.1 in every APAC region at $0.75 input, $0.075 cached and $6 output per 1M
  tokens, 1.2x the global batch meters. GPT-5.2, GPT-5.4 nano and GPT-5.5 have APAC Data Zone standard meters but no
  batch ones, so an APAC batch call on them still gives no total. Same change as token-tariff 0.14.2.

## 0.7.1

- Moonshot: batch pricing for the Kimi K2 models `kimi-k2.7-code` and `kimi-k2.6`, which gave a `Cost` with `batch` set
  and no total before. Moonshot's BatchJob pricing page (platform.kimi.ai/docs/pricing/batch, read 2027-01-02) lists
  both at 60% of the standard price: $0.57 input and $2.40 output, with cache hits at $0.114 (K2.7 Code) and $0.10
  (K2.6, not the $0.096 that 60% of $0.16 would give). The listed cache prices are followed on `moonshotai`. The page
  lists no batch cache write price for them, so a batch call with cache writes gives no total. The main pricing page
  still names only Kimi K3 and K3.1 Pro for batch, and the model list marks the K2 models deprecated, with retirement
  expected in late December 2026 (they stay available to accounts made before November 1). The batch page is the more
  specific source, so it's the one used here. Same change as token-tariff 0.14.1.

## 0.7.0

- Batch pricing for Azure OpenAI, Alibaba Cloud Model Studio, Moonshot and Scaleway, which gave a `Cost` with `batch`
  set and no total before.
- Azure: Microsoft's deployment types page puts Global Batch and Data Zone Batch at 50% less than Global Standard. The
  Azure retail price list (read 2027-01-02) has batch meters at half price for GPT-3.5 Turbo 0125, GPT-4 Turbo,
  GPT-4o, GPT-4o mini, GPT-4.1 (and mini, nano), GPT-5 (and mini, nano), GPT-5.1, GPT-5.2, GPT-5.4 (and mini, nano,
  pro) and GPT-5.5, long context included (GPT-5: $0.625 input, $0.0625 cached, $5 output; GPT-5.5 above 272K: $5 /
  $0.50 / $22.50). GPT-4.1, GPT-4o and older list no batch cache meter, and GPT-5.4 lists $0.13 cached (not half of
  $0.25) and no long-context batch meter, so those calls give no total. Data Zone batch meters are 1.1x the global
  ones, which `region` already applies; an Azure batch call with the APAC rate gives no total, since no APAC batch
  meter was checked. The list is `ModelInfo.azureOpenAIBatchModels`.
- Alibaba: the batch inference page (read 2027-01-02) prices batch input and output at 50% of real time and says batch
  doesn't support context cache. The models differ by region: five in Singapore (`alibaba`) and 24 in Beijing
  (`alibaba-cn`). A batch call with cache tokens gives no total. The lists are `ModelInfo.alibabaBatchModels`.
- Moonshot: the batch pricing page (updated 2026-11-12) bills batch inference at 60% of the standard price, and the
  platform changelog lists kimi-k3 and kimi-k3.1-pro. Every token type is priced at 60% for those (Kimi K3: $1.80
  input, $0.18 cache hit, $9 output), on `moonshotai` and `moonshotai-cn`. The list is `ModelInfo.moonshotBatchModels`.
- Scaleway: its organization quotas page says Batches API requests are billed 50% off standard model prices.
  `ModelInfo.batchFactors` gains `scaleway`.
- README: the batch section now covers Claude on Bedrock and Vertex, added in 0.6.1.
- Ported from token-tariff 0.14.0.

## 0.6.1

- Batch pricing for Claude on Bedrock and Vertex, which gave a `Cost` with `batch` set and no total before. The AWS
  price list for Bedrock (published 2026-12-22) has batch prices for Claude Haiku 4.5, Sonnet 4.5, 4.6 and 5.6, and
  Opus 4.5, 4.6, 5 and 5.6 at half the on-demand price, global and regional alike (Sonnet 4.6: $1.50 / $7.50 global,
  $1.65 / $8.25 regional), and no batch cache prices. Those models are halved in a batch; a call with cache tokens, or
  any other Claude model on Bedrock, still gives no total. Google's partner model pricing page (read 2027-01-02) lists
  Claude batch prices on Vertex at half the standard price, cache writes and hits included (Sonnet 4.6: $1.50 / $7.50,
  cache hit $0.15), so those are halved too. Opus 5.5 is left out: Google lists $2.50 / $12.50 for its batch input and
  output, Anthropic's rate card $2 / $10. Sonnet 5 with cache tokens and calls past a long-context tier (Haiku 5.5
  above 100K input tokens) give no total, since no batch price is listed for them. Region multipliers stack on top as
  before. The lists are `ModelInfo.bedrockClaudeBatchModels` and `ModelInfo.vertexClaudeBatchModels`.
- Ported from token-tariff 0.13.1.

## 0.6.0

- Peak-hour and regional prices. DeepSeek's Models & Pricing page (read 2027-01-02) lists off-peak rates at half the
  peak rates, with peak from 01:00 to 04:00 and 06:00 to 10:00 UTC, Monday through Friday, excluding Chinese public
  holidays. models.dev lists the off-peak rates, so weekday peak calls came out at half their cost. `cost(...)` on
  `Catalog` and `ModelInfo` takes `at:`, and DeepSeek calls in those hours are priced at the peak rate (for
  `deepseek-flash`: $0.30 input, $0.006 cache hit, $1.20 output per 1M tokens). Pass `isHoliday:` to mark Chinese
  public holidays off-peak; without it they count as normal days.
- `region:` and the time and region multipliers in models.dev's v2 API (`cost.multipliers`) are read when the catalog
  has them, as `Pricing.multipliers`. Batch and service tier multipliers aren't used, since `batch` and the model's modes
  price those already. DeepSeek models get the peak rule even without them (`PriceMultiplier.deepseekPeak`).
- Without `at:` or `region:`, costs are the same as before. `Cost.multiplier` is set when a multiplier changed the cost.
- Ported from token-tariff 0.13.0.

## 0.5.1

- Fix: cache writes in Alibaba's OpenAI-compatible chat completions usage were billed at the input price. Qwen models
  before Qwen4 report them only as `prompt_tokens_details.cache_creation_input_tokens`, which wasn't read there.
  Alibaba bills explicit cache writes at 125% of the input price, so those calls came out low. Qwen4 also sends
  `cache_write_tokens` and is read as before. Ported from token-tariff 0.12.2. Thanks @am2rican5 (token-tariff#9).

## 0.5.0

- `ReportedCost` reads the dollar amounts a gateway returns in a usage object (OpenRouter's `cost`,
  `cost_details.upstream_inference_cost` and `is_byok`, Vercel AI Gateway's `market_cost`), separate from the catalog
  estimate in `Cost.totalUSD`. A reported zero stays zero, so a BYOK call that OpenRouter bills at 0 still shows the
  upstream charge. Ported from token-tariff's `reported` usage parser. Thanks @charliesheep7 (#7).

## 0.4.0

- Batch pricing for Groq and xAI. Groq's batch docs (read 2027-01-01) give batch jobs 50% off and say the discount
  doesn't stack with prompt caching: every batch token is billed at half the standard rate regardless of cache status.
  So Groq batch calls are halved, and cache reads in a batch cost half the input price. xAI's pricing page (updated
  2026-12-17) takes 20% off every token type on `grok-4.7`, `grok-4.6`, `grok-4.5`, `grok-4.3`,
  `grok-4.20-multi-agent-0309`, `grok-4.20-0309-reasoning` and `grok-4.20-0309-non-reasoning`, and says other models
  have no batch discount. Those models now get 80% of the list price in a batch, long-context rates included; other
  xAI models still give a `Cost` with `batch` set and no total. `ModelInfo.batchFactors` gains `groq`, and the xAI
  list is `ModelInfo.xaiBatchModels`. Ported from token-tariff 0.12.0.

## 0.3.5

- Fix: audio input in raw Mistral chat completions usage was undercounted. Mistral's API reference says
  `prompt_tokens` does not count audio and `prompt_tokens_details.audio_tokens` does, but audio was read as part of
  `prompt_tokens` as it is for OpenAI, so it was capped at the text input. A Voxtral call with 50 prompt tokens (20 of them
  cached) and 800 audio tokens came out as 30 audio tokens instead of 800. Audio is now added on top when the usage has Mistral's
  `prompt_audio_seconds` field or `total_tokens` is the sum of prompt, completion and audio. OpenAI audio usage is
  read as before. Ported from token-tariff 0.11.7.

## 0.3.4

- Fix: raw xAI chat completions usage lost output tokens. xAI counts reasoning apart from `completion_tokens` and
  adds both into `total_tokens`, but the reasoning was taken out of `completion_tokens` as it is for OpenAI. The
  example in xAI's API reference (9 completion, 94 reasoning) came out as 0 output tokens instead of 9. Reasoning is
  now counted on top when `total_tokens` is the sum of prompt, completion and reasoning. Thanks @am2rican5 (ported
  from token-tariff#4).
- Fix: cached tokens in Alibaba DashScope usage were billed at the full input price. DashScope puts its cache reads
  and writes in `prompt_tokens_details` (`cached_tokens`, `cache_creation_input_tokens`), next to an `input_tokens`
  that includes both, and they weren't read there. The example in Alibaba's context cache docs (1,062 input, 1,024 of
  them cached) came out as 1,062 uncached input tokens instead of 38. Usage from Alibaba's OpenAI- and
  Anthropic-compatible APIs is read as before. Thanks @am2rican5 (ported from token-tariff#5).

## 0.3.3

- Batch pricing for Mistral and for Gemini on Vertex. Mistral's batch docs and FAQ (read 2026-12-31) say batch requests
  get 50% off on every model, so Mistral batch calls are now halved, cache reads included. Google's Vertex batch docs
  and pricing page (read 2026-12-31) give Gemini batch inference a 50% discount, with cache and batch discounts
  stacking on Gemini 3 and later and not on Gemini 2.5. Gemini text models on `google-vertex` now get the same batch
  prices as Gemini's own API. Two cases Vertex's docs don't price still give no total: a batch call with cache writes
  (Vertex lists no batch cache write price), and cache reads on `gemini-3-flash-preview`, `gemini-3.1-pro-preview` (and
  `-customtools`) and `gemini-pro-latest`. Image, embedding and partner models on Vertex aren't batch priced here.
  Claude on Vertex and Bedrock still give no total too: Vertex's Claude batch prices aren't a flat half on every model,
  and Bedrock's batch support varies by model. Same rules as token-tariff 0.11.4.

## 0.3.2

- Fix: batch cache reads on some Gemini models were halved, but Google bills them at the standard cache price there.
  Google's pricing page lists the batch cache price as the same as standard for `gemini-3.1-pro-preview` (and
  `-customtools`), `gemini-3-flash-preview` and `gemini-2.5-flash-lite`, and Google's batch docs say the two discounts
  don't stack on Gemini 2.x. `gemini-pro-latest` follows 3.1 Pro Preview. Those now keep the full cache price in a
  batch; input, output and audio are still halved. A model with no cache price listed still gets half the input price
  for cache reads. Same rule as token-tariff 0.11.3.

## 0.3.1

- Fix: a bare Vertex snapshot id (`claude-sonnet-4-6@20260101`) with `batch: true` got half price from the
  first-party entry. It now gives a `Cost` with `batch` set and no total, since Vertex sets its own batch price. Calls
  without `batch` are priced as before. Same rule as token-tariff 0.11.1.
- Tests for the other 0.11.1 cases: hosts named only in an id prefix fall back without a batch price, provider names
  the catalog doesn't know aren't found, and gateway ids like `openai/gpt-4o` keep the first-party batch price.

## 0.3.0

- Batch API pricing. New `batch: true` on `cost(model:usage:mode:serviceTier:batch:)` and
  `cost(_:mode:serviceTier:batch:)`. OpenAI Batch, Anthropic Message Batches and Gemini Batch Mode bill every token at
  half the standard price, cache reads and writes included. Batch jobs were priced at the full list price before, so
  they came out at 2x.
- Providers with no batch price, and a batch call that also asks for a mode or a non-standard service tier, give a
  `Cost` with `batch` set and no total. `Cost.batch` is true when the call was priced as a batch call.
- An id that names another provider and falls back to the first-party entry (`azure:gpt-4o`, `bedrock/...`) is not
  batch priced, since that provider sets its own batch price.
- `ModelInfo.batchFactors` has the factors, and `Cost.init` takes `batch:`.
- Code that refers to the full old names `cost(model:usage:mode:serviceTier:)` or `cost(_:mode:serviceTier:)` (not
  plain calls) needs the new `batch:` name.
- Same rules as token-tariff 0.11.0.

## 0.2.0

- Service tier and fast mode pricing. models.dev's per-model modes (`experimental.modes`) are read into
  `ModelInfo.modes`, each a `ModelMode` with its `serviceTier` and prices: OpenAI priority (`fast`) and `flex`,
  Anthropic and Vertex Claude `fast`, Azure, Fireworks and AI Gateway priority. Calls in these modes were priced at
  the list price before, so gpt-5.5 on priority came out at 40% of what it costs and flex at 2x.
- `cost(model:usage:mode:serviceTier:)` on `Catalog` and `cost(_:mode:serviceTier:)` on `ModelInfo`.
  `serviceTier` takes what the provider sent back ("priority", "flex", "default"). `Cost.mode` says which mode was
  used, and `ModelInfo.resolveMode` tells you up front.
- A mode listed with no price (OpenAI pro, Bedrock ultrafast) gives a `Cost` with only `mode` set instead of a wrong
  list price. Past a long-context threshold a mode price goes up by the same factor as the model's own tier.
- Same rules as token-tariff 0.10.0.

## 0.1.0

First release.

- `Catalog`: reads the models.dev API (the full `api.json` or one provider) and finds a model from the ids people
  actually pass around: `openai:gpt-4o`, `anthropic/claude-haiku-4.5`, `claude-haiku-4-5-20251001`,
  `models/gemini-2.5-flash-lite`, OpenRouter suffixes like `:nitro`, and Vercel gateway ids.
- `TokenBuckets`: turns raw usage from OpenAI chat and responses, Realtime, Anthropic, Gemini, Bedrock and
  DeepSeek into one set of counts, without double counting cached or reasoning tokens.
- `Pricing.cost`: input, output, reasoning, cache reads, 5m, 1h and 12h cache writes, audio and long-context
  tiers, in USD.
- `ModelInfo.remainingContext` and `shouldCompact` for context window checks.
- `ModelsDev.fetch` and `ModelsDev.load` with a file cache that falls back to stale data when offline.
- Same lookup and cost rules as the [token-tariff](https://www.npmjs.com/package/token-tariff) npm package.
