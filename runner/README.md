<!--
SPDX-FileCopyrightText: Copyright 2026 Carabiner Systems, Inc
SPDX-License-Identifier: Apache-2.0
-->
# Carabiner Publishing Runner Action

`runner` runs a Carabiner publishing runner as a step of a job. The runner
joins the publishing controller **as the repository the job runs in**,
promotes what waits for it (the image the job just built, say) with the
job's own GitHub token, and leaves. Nothing is stored anywhere: no
registry password, no enrollment token, no long-lived runner.

## What it does

1. **Verifies**, when `policy` is set: the subject against the policy, with
   [`ampel/verify`](../ampel/verify). Left out, nothing is verified here; a
   promotion evaluates its own policies in the runner either way.
2. **Logs in as the repository** with the job's GitHub OIDC token
   ([`login`](../login)), for the controller's audience. The token says who
   the runner is and grants nothing.
3. **Runs the runner** (`ghcr.io/carabiner-dev/runner`) with that token and
   the job's GitHub token. It joins, takes the jobs that select it, and
   exits once it has had nothing to do for `exit-when-idle`.

## What must be true

- The repository is **connected** in Carabiner, and the job runs from one
  of its **tracked branches**. A pull request, a tag or another branch is
  refused by the controller.
- The publishing locations the promotion uses take their credential from
  the runner (`credentialSource: runner`) under the name in
  `credential-ref` (`github` by default), and the locations or the
  promotion select this runner by where it runs, in `runsOn`:
  `repository:github/<owner>/<repo>`, `namespace:github/<owner>` or
  `system:github`. A runner that joins as a repository takes no other job.
- The job grants `id-token: write` (to log in) and whatever the promotion
  writes with the GitHub token: `packages: write` for the registry,
  `contents: write` for releases.

## Usage

```yaml
jobs:
  publish:
    runs-on: ubuntu-latest
    permissions:
      id-token: write   # log in as the repository
      packages: write   # what the promotion pushes with the job's token
      contents: read
    steps:
      # ... build and push the image to its source location ...

      - uses: carabiner-dev/actions/runner@<commit>
```

Each release of the action runs one release of the runner, pinned by its
digest (`runner/Dockerfile`), so pinning the action pins the runner too.

The step succeeds when the runner joined and ran what there was, **also
when a promotion failed or there was nothing to promote**: what became of
a promotion is in Carabiner, not in the step's status. It fails when the
runner was not admitted or could not reach the controller.

## Inputs

| Input | Default | Description |
| --- | --- | --- |
| `policy` | _(empty)_ | A policy to verify `subject` against before the runner starts. |
| `subject` | _(empty)_ | What is verified: a file or a hash (`algo:value`). |
| `collector` | _(empty)_ | Collector the verification reads attestations from. |
| `signer` | _(empty)_ | Signer identity slugs for the verification. |
| `context` | _(empty)_ | Contextual values for the policy. |
| `controller` | `backchannel.carabiner.dev:443` | The publishing controller, `host:port`. |
| `audience` | `https://backchannel.carabiner.dev` | Audience of the repository's token: the controller's URL. |
| `exchange-url` | `https://auth.carabiner.dev` | The token exchange server. |
| `github-token` | `github.token` | The token the runner reaches GitHub with. Handed to the runner and nothing else. |
| `credential-ref` | `github` | The name the token is handed under: the locations' `credentialRef`. |
| `exit-when-idle` | `2m` | How long the runner waits with nothing to do, its first job included. |
| `image` | _(the release this action is pinned to)_ | Another image of the runner to run in its place. Pin it to a digest. |

## Notes

- The repository's token lasts thirty minutes and the runner's connection
  ends with it: a promotion that takes longer is cut.
- Verifying against evidence in Carabiner's store needs a login of the
  job's own before this action, which the action does not make: the
  ordinary one, with the scope to read attestations. The verification
  reads the store with it; the runner's own login is apart and does not
  replace it.

  ```yaml
  - uses: carabiner-dev/actions/login@<commit>
    with:
      scope: attestations:read
  - uses: carabiner-dev/actions/runner@<commit>
    with:
      policy: <policy>
      subject: <subject>
      collector: <the store's collector>
  ```
- The defaults are Carabiner's own addresses. Another environment names
  its three: `exchange-url` (where the job logs in), `audience` (the
  controller's URL) and `controller` (its `host:port`).
- Tokens reach the container through its environment, never a command line.
