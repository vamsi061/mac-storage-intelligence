# Getting help

Start with the [installation and usage guide](README.md). Search [existing issues](https://github.com/vamsi061/mac-storage-intelligence/issues) for your macOS version, integration or error. For a new problem, [choose an issue form](https://github.com/vamsi061/mac-storage-intelligence/issues/new/choose). For suspected unsafe operations or disclosure of private data, use [private security reporting](SECURITY.md).

## Before filing

- **The app will not open.** Record the exact macOS warning, where you got the build and its version. For a release with a checksum, put the DMG and `SHA256SUMS` together and run `shasum -a 256 -c SHA256SUMS` there. Stop if verification fails. An ad-hoc build can still be blocked by Gatekeeper. Keep macOS protections enabled.
- **Storage totals differ.** Compare the same volume, scan scope and time. Check for permission errors, exclusions and pending scans. A logical file size can differ from physical allocation. APFS snapshots, shared blocks and files still in Trash can affect free space.
- **A model or developer tool is missing.** Include the integration name, version and whether its local service or CLI is available. Leave out authentication tokens, socket addresses and private repository names.
- **Something was removed unexpectedly.** Stop further cleanup. Check Finder's Trash and your backups. Preserve the exact action and error text privately. Some official cleanup commands and permanent deletions have no in-app undo.

Include a minimal example using disposable data, your app version or commit, macOS version and chip family. Replace personal paths with examples such as `~/Test/Models`. Review screenshots and diagnostics for names and credentials before sharing. Support is community based.
