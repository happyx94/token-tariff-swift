# Changelog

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
