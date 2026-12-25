# Contributing

Thanks for your interest in contributing to rails-local-ci!

## Setup

```bash
git clone https://github.com/its-magdy/rails-local-ci.git
cd rails-local-ci
bundle install
```

## Running Tests

```bash
bundle exec ruby test/continuous_integration_test.rb
```

Run against a specific Rails version (`rails-7.1`, `rails-7.2` or `rails-8.1`):

```bash
bundle exec appraisal install
bundle exec appraisal rails-8.1 ruby test/continuous_integration_test.rb
```

Rails 5.2–7.0 use a separate Gemfile and an older Ruby (2.4 for Rails 5.2, 2.7 for 6.0–7.0):

```bash
export BUNDLE_GEMFILE=gemfiles/legacy.gemfile RAILS_VERSION=7.0
bundle install
bundle exec ruby test/continuous_integration_test.rb
```

Run `unset BUNDLE_GEMFILE RAILS_VERSION` afterwards to go back to the default bundle.

CI runs the full version matrix on every pull request.

## Implementation Sync

This gem tracks Rails `main`. The core class (`lib/active_support/continuous_integration.rb` and `continuous_integration/group.rb`) is kept in sync with the upstream Rails implementation. If you're syncing a new upstream commit, update the sync note in `AGENTS.md`.

## Submitting Changes

1. Fork the repo and create a branch from `main`
2. Make your changes and add tests if applicable
3. Ensure tests pass
4. Open a pull request with a clear description of the change

## Reporting Bugs

Open an issue at https://github.com/its-magdy/rails-local-ci/issues.
