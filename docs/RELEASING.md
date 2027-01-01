# Releasing

Merging a release pull request builds the app on GitHub and publishes it. People get it from the install line, the DMG on the release page or the Update button in the app. All three use the same `Kedvio.dmg`.

## Once: protect the repository

- **`main`:** changes only through a pull request, with its checks passed and its conversations resolved. An admin can skip this when merging a pull request, but can't push to `main`.
- **Version tags:** nobody can move or delete a `v*` tag.
- **Releases:** the files of a published release can't be changed. A version number can't be used again, even if the release or the repository is deleted.

```sh
gh api repos/chitrank2050/kedvio-app/rulesets --input .github/rulesets/main.json
gh api repos/chitrank2050/kedvio-app/rulesets --input .github/rulesets/tags.json
gh api --method PUT repos/chitrank2050/kedvio-app/immutable-releases
```

GitHub allows rules on a free account only when the repository is public. It doesn't read the files by itself: after changing one, change the rule in **Settings › Rules** too. If a job's name in the workflows changes, change it in `main.json` and in the rule as well, or no pull request can be merged.

## Once: make the update key

The app installs only updates signed with this key. It has two halves: the private half signs, and the public half is inside every copy of the app.

> [!WARNING]
> If the private half is lost, people who have the app can't update with the button any more and must install it again. If someone else gets it, they can sign updates too. Never commit it.

```sh
swift package resolve
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account kedvio
```

This saves the private half in your Keychain and prints the public one. Put the public half in `scripts/release.sh`, as the default of `update_key`:

```sh
update_key=${KEDVIO_UPDATE_KEY:-the-public-key}
```

On GitHub, protect the key before you add it:

- Protect the repository as above.
- **Settings › Environments:** create `release`, limit it to tags that match `v*`, and add yourself as a required reviewer. Every release then waits for your approval. Leave **Prevent self-review** off, or nobody can approve it.

Anyone who can publish a release decides what the install line downloads next. Keep two-factor sign-in on, and think twice before giving someone write access.

Then copy the private half to a password manager and to GitHub, without leaving it on disk. This needs the [GitHub CLI](https://cli.github.com), signed in with `gh auth login`:

```sh
folder=$(mktemp -d)
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account kedvio -x "$folder/key"
pbcopy < "$folder/key"
```

Paste it into your password manager and save it. Then:

```sh
gh secret set KEDVIO_SIGNING_KEY --repo chitrank2050/kedvio-app --env release < "$folder/key"
rm -r "$folder"
pbcopy < /dev/null
```

If GitHub refused the key, fix the cause and run both blocks again. The key is still in your Keychain.

## For each version

1. Start a branch named for the version, such as `chore/release-v1.2.3`.
2. Add a `## 1.2.3` part to [CHANGELOG.md](../CHANGELOG.md), written for people who use the app. It becomes the release notes.
3. If there is a new `kedvio` command, change its version and checksum in `scripts/fetch-cli.sh`.
4. Open a pull request and merge it when its checks pass. **Merging starts the release:** GitHub tags the merged commit and waits for its tests.
5. Approve the release when GitHub asks. It then builds, signs and publishes.
6. When it is published, press **Update** in the version before, if there is one. Then try the install line from the README.

The job that builds and signs can't publish, and the job that publishes never sees the key and runs no code from the repository. Pushing a version tag by hand starts the same release.

To check where a download was built, run `gh attestation verify Kedvio.dmg --repo chitrank2050/kedvio-app`. This works for versions after 0.1.0.

## Without GitHub's build

The same script runs on a Mac and signs with the key in your Keychain. It publishes nothing. Tag the commit first, so the files match it:

```sh
git tag -a v1.2.3 -m "Kedvio 1.2.3"
sh scripts/release.sh 1.2.3
```

In a public repository, pushing the tag would start GitHub's build too. Turn that off, publish, and turn it on again:

```sh
gh workflow disable release.yml --repo chitrank2050/kedvio-app
git push origin v1.2.3
cd .build/release
gh release create v1.2.3 --repo chitrank2050/kedvio-app --verify-tag --title "Kedvio 1.2.3" --notes-file notes.md Kedvio.dmg Kedvio.dmg.sha256 appcast.xml
gh workflow enable release.yml --repo chitrank2050/kedvio-app
```

## If something goes wrong

**The build failed because of the code.** The tag can't be moved, so fix it and release the next version number.

**A job failed for another reason.** Choose **Re-run failed jobs**. If publishing stopped halfway, first delete the draft it left on the releases page.

**A release is bad.** Publish a fixed version with a higher number. The button never goes back to a lower one. Until it's ready, mark the version before as the latest release on GitHub, so nobody new gets the bad one.
