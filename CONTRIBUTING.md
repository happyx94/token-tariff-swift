# Contributing

Bug reports and PRs are welcome. Small focused PRs are easiest to review.

## Before you start

- For a new feature or a change in how costs are worked out, open an issue first so we can agree on the shape.
- Issues labeled `good first issue` are small and link the code and docs they need.
- This is a port of the [token-tariff](https://github.com/happyx94/token-tariff) npm package, and both should give
  the same answer for the same model id and usage. If the npm package already does what you're adding, follow its
  rules and link the code.
- Link the provider's own docs or pricing page for any usage field or price rule you add. Prices themselves come from
  models.dev, so a wrong price belongs there, not here.

## Running the checks

Swift 6.0 is the oldest supported version and the package depends only on Foundation. Please keep it that way. CI
builds with warnings as errors and runs the tests on Linux and Android, and on macOS for release tags:

```sh
swift build -c release -Xswiftc -warnings-as-errors
swift test
```

A new test class also needs adding to the "Check the tests ran" list in `.github/workflows/ci.yml`, so CI notices if
it gets skipped.

Public API needs doc comments. CI builds the docs with DocC and fails on warnings. To check locally, add the
[swift-docc-plugin](https://github.com/swiftlang/swift-docc-plugin) for the run (don't commit it) and run:

```sh
swift package generate-documentation --target TokenTariff --warnings-as-errors
```

Most tests use the small catalog in `Tests/TokenTariffTests/Fixture.swift`. Add the models you need there rather than
fetching models.dev.

## Releases

Add a line for your change at the top of `CHANGELOG.md` under an `Unreleased` heading. Releases are tagged from
`main`.

## Security

Please report security problems privately, as described in [SECURITY.md](SECURITY.md).
