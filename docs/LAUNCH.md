# Launch and release guide

**Maintainer** [Kallepalli Guru Vamsi](https://github.com/vamsi061) · [Source](https://github.com/vamsi061/mac-storage-intelligence) · [MIT](../LICENSE)

Start with Mac developers and people who run models locally. The first demonstration should answer one concrete question. If two differently named weights files match, how do I check both locations before deciding what to keep?

## Before the first tag

- Protect `main` and restrict who can create, move or delete `v*` tags. Require pull request review, the macOS job, dependency review and CodeQL checks. Enable the dependency graph, Dependabot alerts, secret scanning, push protection and private vulnerability reporting where available. Verify the [private reporting link](../SECURITY.md) from a non-maintainer account.
- Use [advanced CodeQL setup](../.github/workflows/security.yml) for this repository. Check the Actions tab for successful Swift, Python and Actions analyses and review findings. Review [Dependabot changes](../.github/dependabot.yml) against upstream releases before merging. Keep Actions pinned to full commit hashes.
- Review the app name, icon rights, MIT notice and third-party attributions. Check screenshots and sample data for private filenames and account details. Verify the README and release notes describe the actual build, permissions, data access and limitations.
- Record the tested macOS versions and hardware. Include a clean install and upgrade, minimum supported OS, physical Intel and Apple silicon, denied permissions, an external drive, a disconnected drive, cancellation, recovery from Trash, keyboard navigation, VoiceOver and both appearances. Use disposable fixtures. Record untested cases explicitly.
- Confirm a real external copy with a standalone model, check the digest, open the copy in its runtime and switch back to the original. Check that a pre-existing destination stays unchanged. Never demonstrate deletion using a real model store.

## Prepare a draft

1. Update `CFBundleShortVersionString` in [Info.plist](../Resources/Info.plist) to `X.Y.Z`, increment `CFBundleVersion`, and document changes and known limitations. Merge the reviewed change after [CI](../.github/workflows/ci.yml) passes. Review the checks on the exact commit to be tagged.
2. From a clean checkout of that commit, confirm the remote and version. When authorized to release, create and push only the intended annotated tag.

   ```sh
   git remote get-url origin
   git status --short --branch
   git log -1 --oneline
   version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
   git tag -a "v$version" -m "Mac Storage Intelligence v$version"
   git push origin "refs/tags/v$version"
   ```

3. The [tag workflow](../.github/workflows/release.yml) reruns CI. A mismatch between tag and app version stops the build. It tests, packages, mounts and verifies the universal DMG. The separate release job compares the downloaded DMG's digest and filename against `SHA256SUMS` and creates a **draft** with generated release notes. It uses the workflow token with repository write access only in that job.
4. Download both draft assets into an empty folder. Run `shasum -a 256 -c SHA256SUMS` there and check the output for `Mac-Storage-Intelligence-vX.Y.Z.dmg: OK`. Verify the tag, source commit and app version agree. Test the downloaded build on a clean Mac. If any step fails, keep the draft private and investigate. Never move a published tag to replace an artifact.
5. Edit the generated notes to describe the most useful change, permissions, recovery limits, tested configurations, signing status, upgrade guidance and known issues. Include [support](../SUPPORT.md) and [private reporting](../SECURITY.md). Review the final draft before manual publication.

**Distribution decision.** The current automation produces an ad-hoc build without notarization. Keep this stage focused on source builds and developer testing. Before recommending a binary to the general public, arrange Developer ID signing, hardened runtime and notarization, staple and validate the result, and verify Gatekeeper acceptance on a clean Mac. Generate fresh checksums for the final bytes and update the signing statement in the release workflow. Keep signing credentials out of pull request jobs.

If a published build may harm data, pause promotion, warn users on the affected release, direct reports to the private channel and identify the last verified safe version if known. Publish any fix under a new version with a regression test and clear recovery guidance.

## Organic launch plan

| When | Audience and action | Useful feedback |
| --- | --- | --- |
| Before launch | Invite a few Mac developers and local AI users to build from source and try a synthetic folder. Include users with small internal drives and external SSDs. | Can they tell what was scanned, what matches, and whether a copy frees space? |
| Launch day | Post the short Digital Portal demo below with captions, a link to the repository, and a visible signing caveat. Pin the setup instructions. | Which setup step caused confusion? |
| Next few days | Where self-promotion is permitted, share the duplicate-model example in a local AI community and a separate developer-cache walkthrough in a Mac development community. Disclose authorship. Answer questions in each thread. | Which model layout or package manager needs better coverage? |
| After a week | Turn reproducible reports into issues, label approachable documentation and fixture tasks, and post a short follow-up with fixes, unresolved risks and contributor credit. | Which problems recur, which have fixes, and what still blocks installation? |

Use aggregate GitHub traffic, release downloads and the quality of reproducible reports to choose the next improvement. Keep app telemetry out of this exercise. Do not equate downloads with active users or estimated space with measured savings.

## Digital Portal announcement draft

> I found two model files with different names. How can I tell whether I downloaded the same weights twice?
>
> I built Mac Storage Intelligence to help answer questions like that on a Mac. Choose a folder and Duplicates checks matching sizes by reading and hashing the files locally. You can reveal both paths in Finder before deciding what to keep. Developer storage also shows supported caches and the cleanup tools available for them.
>
> The project is open source under MIT. For now, it's a developer preview. The build is ad-hoc signed and isn't notarized. The repository includes source build instructions.
>
> If you run models locally, which storage layout should I test next? Please leave private paths and model names out of replies.
>
> [Mac Storage Intelligence on GitHub](https://github.com/vamsi061/mac-storage-intelligence) · Kallepalli Guru Vamsi

## Digital Portal demo script · 40 seconds

Record in a clean test account with notifications hidden. Prepare a folder containing two copies of the same small, redistributable standalone model with different names and a same-size file with different contents. Use a separate test SSD with an empty folder. Show actual results, caption any time cuts and blur identifying paths. Keep the original in place.

| Time | Screen | Voiceover |
| --- | --- | --- |
| 0–5 s | Show the three filenames and sizes in Finder. | “Three files, the same size. Which two contain the same model?” |
| 5–14 s | Open **Duplicates → Choose folder…** and select the test folder. | “I choose the folder to check. The app reads matching-size files here on my Mac and compares their SHA-256 hashes.” |
| 14–22 s | Show the two matching files, then **Reveal**. | “These two match even though their names differ. I can see both locations before I touch either file.” |
| 22–32 s | Open **Model migration → Copy to drive…**. Review paths and show the verified copy after completion. | “For a standalone model, I can copy it to an external drive and verify it. My original stays put, so this step frees no space.” |
| 32–40 s | End on the repository and the developer preview notice. | “I'm Kallepalli Guru Vamsi. The source is on GitHub. Which Mac storage workflow should I try next?” |

If no external test drive is available, replace the copy segment with **Developer storage** and show a detected cache without running a command. Say “I can also inspect developer caches and review the cleanup method before deciding what to run.”
