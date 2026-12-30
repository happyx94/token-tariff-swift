# Changelog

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
