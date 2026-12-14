# Contributing to Vertical

Thank you for your interest in Vertical.

Vertical is an independent, native, minimal, and customizable web browser for macOS. We welcome contributions that improve its performance, reliability, privacy, accessibility, and user experience.

## Our principles

Contributions should feel native to macOS, keep the browser responsive and protect user data. Prefer straightforward solutions that respect existing workflows.

## How to contribute

1. Discuss substantial changes in a GitHub issue.
2. Fork the repository.
3. Create a focused development branch.
4. Implement and test your changes.
5. Submit a pull request explaining your approach and results.

Use the repository's bug report and feature proposal forms when available. Pull requests should follow the provided template. Never include sensitive diagnostics in public reports.

## Development guidelines

Prefer Swift, SwiftUI, AppKit and documented WebKit APIs. Private WebKit integrations need maintainer review, compatibility safeguards and appropriate fallbacks.

Avoid unnecessary dependencies and background processing. Preserve sessions, extensions, preferences and user data. Test using an isolated profile and include reproducible measurements for performance changes.

Never submit credentials, private paths, user data or private logs. Report vulnerabilities according to [SECURITY.md](SECURITY.md).

## AI-assisted contributions

AI-assisted development is welcome. Contributors remain responsible for understanding, reviewing, testing, and maintaining their submitted code.

Significant AI-assisted changes should be disclosed. Unverified or unnecessarily complex generated code may be rejected. Contributors must verify their right to submit and redistribute all material.

## Licensing

Contributions are submitted under GPL-3.0-only, unless separately identified compatible third-party licensing applies.

Contributors retain their copyright and must preserve applicable upstream notices.

New contributions should include a [Developer Certificate of Origin](https://developercertificate.org/) sign-off using `git commit -s`. Use an email address you are comfortable making public. The sign-off is not an assignment of copyright.

## Review process

Maintainers retain final approval over architectural decisions, product direction, and pull requests.

Automated reviews are advisory and do not replace human review.

Thank you for helping make Vertical better.
