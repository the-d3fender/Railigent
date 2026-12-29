# Contributing to Railigent

Thank you for your interest in contributing to Railigent!

## Development Setup

1. Clone the repository and install dependencies:

```bash
git clone https://github.com/the-d3fender/railigent.git
cd railigent
bundle install
```

2. Run the full Minitest test suite (all tests run offline with zero paid AI APIs):

```bash
bundle exec rake test
```

3. Verify Zeitwerk eager loading:

```bash
bundle exec ruby -Ilib -e 'require "railigent"; Railigent.loader.eager_load; puts "OK"'
```

## Guidelines

- Follow idiomatic Ruby and Rails conventions over configuration.
- Keep runtime dependencies minimal; prefer Ruby stdlib and core Rails libraries (`activesupport`, `activejob`, `railties`, `zeitwerk`).
- Active Record must remain an optional dependency — never require `active_record` unconditionally at load time.
- Every new feature or bug fix must include Minitest tests that run completely offline using `Railigent::Providers::Mock` or local loopback servers.
- Never commit API keys, credentials, or real user data.
- Security changes should include regression tests in `test/security/`.

## Pull Request Checklist

- [ ] Tests pass via `bundle exec rake test`
- [ ] Zeitwerk eager loading passes both with and without Active Record loaded
- [ ] Documentation updated (`README.md`, `docs/`, `CHANGELOG.md`)
- [ ] Commit messages are clear and descriptive

## Code of Conduct

All contributors are expected to abide by our [Code of Conduct](CODE_OF_CONDUCT.md).
