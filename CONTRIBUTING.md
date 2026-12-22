# Contributing to BookOrbit Edge

BookOrbit Edge maintains a fork of the BookOrbit plugin for KOReader. Contributions here focus on the plugin and its documentation. If a bug also affects the official plugin, consider reporting it upstream so both projects can benefit from the fix. [Upstream BookOrbit](https://github.com/bookorbit/bookorbit)

## Report a bug

Include the BookOrbit Edge commit or version, your KOReader and BookOrbit server versions, and your device model. Describe how to reproduce the issue, what you expected, and what happened. If you include logs or screenshots, remove credentials and personal information before posting.

## Make a change

1. Fork this repository, clone your fork, and create a branch from `main`.
2. Keep your change focused and follow the surrounding Lua and test conventions. When fixing a bug, add or update a spec if it can cover the failure.
3. Run the relevant checks from the repository root. [Plugin checks](README.md#run-the-plugin-checks)
4. Open a pull request against `main`. Explain what changed for users, how you verified it, and any limitations you found. For interface changes, include a screenshot or a short recording when it helps reviewers see the behavior.

For upstream imports, follow the Git subtree workflow. [Track upstream](README.md#track-upstream)

## Test on KOReader

For changes that affect device behavior, copy `koreader-plugin/bookorbit-edge.koplugin/` into `koreader/plugins/` and restart KOReader. Exercise the changed behavior and note the device, KOReader version, and BookOrbit server version in the pull request.

## Update translations

When you change user-facing Lua strings, regenerate the translation template with `bash koreader-plugin/l10n/extract.sh` and include it in the change. Run `luajit koreader-plugin/l10n/check.lua` with GNU gettext installed. [Translation guide](koreader-plugin/l10n/README.md)

## AI use and disclosure

AI assistance is welcome in submitted code, tests, documentation, and translations. This policy applies to contributors and maintainers alike.

- **Own the work.** You are responsible for all code you submit as if you wrote it yourself. Review and understand the full diff, verify that the change works, and be ready to explain your decisions and tests during review.
- **Disclose substantial AI assistance.** If AI generated or materially shaped any part of the submitted change, name the tool and describe what it helped with in your pull request description. Disclosure is optional for routine autocomplete, proofreading of submitted files, and asking AI for explanations.
- **Write project communications by hand.** Write your own issue reports, pull request descriptions, code review comments, discussion posts, and replies. This includes writing the AI disclosure yourself.

## License and attribution

Preserve the license, copyright, and attribution notices when modifying or moving upstream files. [License](LICENSE) · [Additional terms](ADDITIONAL_TERMS.md) · [Attribution notice](NOTICE)
