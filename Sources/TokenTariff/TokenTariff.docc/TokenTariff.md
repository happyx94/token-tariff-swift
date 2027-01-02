# ``TokenTariff``

Price LLM token usage with models.dev data.

## Overview

Load the models.dev catalog, turn a provider's raw `usage` object into ``TokenBuckets``, and get a ``Cost``.

```swift
let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("models-dev.json")
let catalog = try await ModelsDev.load(cacheFile: cache).catalog

let usage = try TokenBuckets(usageJSON: usageData)
let cost = catalog.cost(model: "anthropic/claude-haiku-4.5", usage: usage)
```

Prices are USD per million tokens. A ``Cost`` field is nil when its price is unknown, and ``Cost/totalUSD`` sums the
parts that could be priced.

``Catalog/model(_:)`` finds a model from the ids APIs and SDKs return: `provider:model`, `provider/model`, bare ids,
dated ids, dots or dashes in versions, Gemini's `models/` prefix, OpenRouter routing suffixes and Vercel AI Gateway
ids. It returns nil when it can't find the model. A provider-qualified id the provider doesn't list falls back to
the first-party entry; ``Catalog/model(provider:model:)`` looks in one provider only.

Pass `mode` or `serviceTier` to price a call made on a faster or cheaper service tier, such as OpenAI priority
and flex or Anthropic's fast mode, `batch: true` for a call made through a batch API, and `at` or `region` for prices
that depend on when or where a call ran, such as DeepSeek's peak hours. See
``ModelInfo/cost(_:mode:serviceTier:batch:at:region:isHoliday:)``.

## Topics

### Catalog

- ``Catalog``
- ``ModelInfo``
- ``ModelLimits``
- ``ModelMode``
- ``CatalogError``

### Loading models.dev

- ``ModelsDev``

### Usage

- ``TokenBuckets``
- ``RawJSON``

### Prices and cost

- ``Pricing``
- ``PriceTier``
- ``PriceMultiplier``
- ``Cost``
- ``ReportedCost``
