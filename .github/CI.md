# CI runners

macOS jobs run on the self-hosted `scaleway-macos` runner group, in every
workflow. Ubuntu jobs run on the self-hosted `stream-public-amd64` group
(`public-amd64-2core`, or `public-amd64-small` for tiny jobs).

## Run PR checks

1. Give this repository access to the `scaleway-macos` runner group. The group
   must allow public repositories.
2. Use the prepared Stream macOS image with an ephemeral VM for each job.
3. Open a PR, or select **Actions → Smoke Checks → Run workflow** on your branch.

There is no self-hosted input. Shell scripts read `RUNNER_ENVIRONMENT`.
Composite actions use the equivalent `runner.environment` context.

## Reuse the image

- Ruby setup uses `ruby/setup-ruby` on every runner. The image has no Ruby
  runtimes or gem bundle, so self-hosted jobs download Ruby 3.3.14 like
  GitHub-hosted jobs.
- SPM setup links `spm_cache` to `SPM_CACHE_PATH` when that directory exists.
  Otherwise, it creates an empty checkout-local cache. It does not replace
  an unrelated existing directory.
- Bootstrap reuses matching tools. It installs missing or mismatched tools.
- Simulator setup reuses available runtimes and devices. It installs or creates
  only what is missing.

All jobs cache gems with `bundler-cache`. GitHub-hosted jobs keep remote SPM
caching; self-hosted jobs skip it. UI, Common UI, and E2E jobs still download build products from
Build Test App and Frameworks. Each job runs in a separate VM, so those products
must be transferred. Demo builds and SPM integration build independently.

Test jobs upload raw Xcode logs on success and failure. Download the
`xcode-logs-*` artifact from the workflow run to inspect the unformatted output.
