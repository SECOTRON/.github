# Security Policy

This policy applies to every SECOTRON repository that does not ship its own `SECURITY.md`.

## Reporting a vulnerability

Please **do not open a public issue** for a security problem. Use GitHub's
**private vulnerability reporting** (the repository's *Security* tab → *Report a
vulnerability*), or email [support@secotron.eu](mailto:support@secotron.eu) with:

- what you found and the impact you expect,
- the affected product and version,
- steps or a configuration that reproduce it.

You will get an acknowledgement, and a fix or a mitigation plan as soon as it has been
assessed. Please allow time for a fix before disclosing publicly.

## Release signing

SECOTRON Windows releases are Authenticode-signed through Azure Artifact Signing and carry
GitHub build-provenance attestations. A release file that is unsigned, or signed by anyone other
than SECOTRON, did not come from us; please report it.
