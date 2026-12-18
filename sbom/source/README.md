# sbom/source

A reusable GitHub Action that generates the SBOM (Software Bill of Materials)
of a repository from the codebases
[unpack](https://github.com/carabiner-dev/unpack) discovers in it.

The action runs `unpack extract` on the repository to produce one SBOM of it,
with every codebase it holds, in SPDX 2.3, SPDX 3.0.1 or CycloneDX format. It
can write one SBOM for each codebase instead.

## Usage

```yaml
- uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
```

That's it. With no inputs, the action will:

1. Install `unpack` into the runner
2. Discover all codebases in the repository
3. Generate one SPDX SBOM of the repository, with all of them
4. Write it to a temporary directory, named in the `files` output

## Inputs

| Input | Required | Default | Description |
| --- | --- | --- | --- |
| `codebases` | No | `""` | Newline-separated list of codebase IDs to generate SBOMs for (e.g. `golang:.`, `npm:frontend`). When empty, generates for all discovered codebases. |
| `ecosystems` | No | `""` | Newline-separated list of ecosystems to include (e.g. `golang`, `npm`, `rust`). When empty, all ecosystems are included. |
| `ignore` | No | `""` | Newline-separated list of path patterns to pass to `unpack ls --ignore` when discovering codebases. |
| `files` | No | `false` | Include file information in the generated SBOMs. |
| `format` | No | `spdx3` | SBOM format: `spdx` (SPDX 2.3), `spdx3` (SPDX 3.0.1) or `cyclonedx` (also accepts `cdx`). |
| `unified` | No | `true` | Generate one SBOM of the whole repository, with all of its codebases (or those selected with `codebases` or `ecosystems`). Set to `false` to generate one SBOM for each codebase instead. Needs an unpack release with `--unified`: an older one fails. |
| `ext-ref` | No | `""` | Newline-separated list of external references to add to what the SBOM describes, each as `TYPE:url` (e.g. `vcs:https://github.com/org/repo`, `website:https://example.com`). CycloneDX keeps every type; SPDX 2.3 keeps package manager and security types and writes the rest as `OTHER`. |
| `attest` | No | `false` | Wrap the generated SBOMs in in-toto attestations. |
| `sign` | No | `false` | Sign the attestations into sigstore bundles (implies `attest`). Requires the job to grant `id-token: write`. |
| `networking` | No | `""` | Network access level unpack may use while resolving dependencies: `essential`, `full` or `disabled`. When empty, unpack's own default (`essential`) applies. |
| `output-path` | No | `""` | Directory where generated SBOMs will be written. When empty, a temporary directory is created automatically. |
| `push-to-release` | No | `""` | When set, upload the generated SBOMs to the GitHub release matching this tag (e.g. `v1.2.3`). Requires `GH_TOKEN` to be set in the environment. |

## Permissions

When using `push-to-release`, the token set in `GH_TOKEN` must have `contents: write`
permission to upload assets to the GitHub release.

Signing (`sign: 'true'`) uses the workflow's own identity, so the job also
needs `id-token: write` permission to request an OIDC token. The action fails
early with a clear error when signing is requested without it.

## Outputs

| Output | Description |
| --- | --- |
| `files` | Newline-separated list of generated SBOM file paths |

## Filename Convention

The SBOM of the repository is named after it:

```
{github-org}-{repo-name}.spdx.json
```

With `unified: 'false'` each codebase gets a file of its own, named with its
id:

```
{github-org}-{repo-name}-{codebase-id}.spdx.json
```

Where colons and slashes in the codebase ID are replaced with dashes.

**Examples** (for the `carabiner-dev/unpack` repository):

| What | Filename |
| --- | --- |
| The repository | `carabiner-dev-unpack.spdx.json` |
| `golang:source/golang/testdata/with-replace`, on its own | `carabiner-dev-unpack-golang-source-golang-testdata-with-replace.spdx.json` |
| `golang:.`, on its own (multiple top-level) | `carabiner-dev-unpack-golang.spdx.json` |
| `golang:.`, on its own (only top-level codebase) | `carabiner-dev-unpack.spdx.json` |

The extension follows the format: `.spdx.json`, `.spdx3.json` or `.cdx.json`,
whether the file holds a bare SBOM, an in-toto statement (`attest: 'true'`) or
a sigstore bundle (`sign: 'true'`).
unpack names these files itself, and releases that predate the SPDX 3 case in
`codebaseOutputFilename` write a bare `.json` for `spdx3`; the action picks up
whichever of the two it finds, so read the `files` output rather than
reconstructing the names.

## One SBOM of the repository, or one for each codebase

By default the action writes a single SBOM of the whole repository, rooted at
the repository and holding every codebase in it, or those selected with
`codebases` or `ecosystems`. With `unified: 'false'` each codebase gets an
SBOM of its own:

```yaml
- uses: carabiner-dev/actions/sbom/source@<sha> # <version>
  with:
    unified: 'false'
    sign: 'true'
```

Attested, the two differ in what they are about. The attestation of a codebase
names the codebase: its package URL at its version, with the commit as its
digest. The attestation of the unified SBOM names the repository at the
commit, `pkg:github/org/repo@<commit>` on GitHub, which is what to look for
when asking about a commit and not about one of its packages. Both say where
to get the code, as the VCS locator of the revision.

## Examples

### Generate the SBOM of the repository

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
```

### Include only the Go and npm ecosystems

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    with:
      ecosystems: |
        golang
        npm
```

### Include specific codebases

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    with:
      codebases: |
        golang:.
        npm:frontend
```

### CycloneDX format with file information

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    with:
      format: cyclonedx
      files: 'true'
      output-path: sboms/
```

### Add external references

Links from what the SBOM describes to resources outside it. With the default
SBOM of the repository they go on the repository; with `unified: 'false'`, on
each codebase.

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@<sha> # <version>
    with:
      format: cyclonedx
      ext-ref: |
        website:https://example.com
        issue-tracker:https://github.com/org/repo/issues
```

### Ignore vendor directories

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    with:
      ignore: |
        vendor
        third_party
```

### Signed SBOM attestations

Generate an SPDX 2.3 SBOM with file information, wrap it in an in-toto
attestation and sign it with the workflow's identity. The bundle lands in
`attestations/` ready to be packed with other evidence. Signing needs
`id-token: write`, and `networking: full` lets unpack reach package registries
while resolving dependencies.

```yaml
permissions:
  id-token: write
  contents: read

steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    with:
      format: spdx
      files: 'true'
      sign: 'true'
      networking: full
      output-path: attestations/
```

### Upload SBOMs to a GitHub release

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1

  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    with:
      output-path: /tmp
      push-to-release: ${{ steps.tag.outputs.tag_name }}
    env:
      GH_TOKEN: ${{ github.token }}
```

### Upload SBOMs as artifacts

```yaml
steps:
  - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1

  - uses: carabiner-dev/actions/sbom/source@2f56fd66c5ef961f72bca3dbacbbfbd9acc717ee # v1.3.2
    id: sbom
    with:
      output-path: sboms/

  - uses: actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9 # v7.0.2
    with:
      name: sboms
      path: sboms/
```
