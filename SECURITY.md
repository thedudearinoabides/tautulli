# Security policy

## Reporting a vulnerability

Please report security problems in this repository's build pipeline,
scripts or image configuration privately through GitHub's
[private vulnerability reporting](https://github.com/thedudearinoabides/tautulli/security/advisories/new).
Do not open a public issue.

Vulnerabilities in Tautulli itself (its source code or the libraries it
vendors) must be reported to the Tautulli project as described in
[its security policy](https://github.com/Tautulli/Tautulli/security/policy);
this project cannot fix them.

## What is scanned

- **Image:** every build and a daily rescan, with Trivy. Fixable MEDIUM or
  higher findings outside Tautulli's own source tree (Alpine packages and the
  Python packages this repository installs) block a release; all findings
  are published (run summary, Security tab, signed `vuln` attestation on
  every image).
- **Code:** every push and pull request: ShellCheck (shell scripts),
  Hadolint (Dockerfile), zizmor and CodeQL (GitHub Actions workflows), and
  Trivy (secrets, misconfiguration, pinned Python dependencies). Results are
  in the Security tab.
- **Practices:** OpenSSF Scorecard, published at scorecard.dev.

## Release integrity

The Tautulli source is fetched for the exact commit that the release tag
points to, and the build refuses it unless its SHA-256 matches the one
recorded when the release was resolved. Tag, commit and checksum are image
labels. Images are only built and pushed from `main`, by this repository's
workflow, in a protected environment. Every image is signed with Sigstore
(keyless) and carries an SBOM and a vulnerability attestation; see the
README for `cosign verify` commands.
