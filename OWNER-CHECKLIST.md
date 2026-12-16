# Owner checklist: Hackage for exponentialcms-client

The release workflow (`.github/workflows/release.yml`) already turns every tag `v<version>` into a GitHub release with
the source package, the Haddock documentation and `SHA256SUMS` attached. Hackage has no trusted publishing: the job
`Hackage` uploads with an API token in the repository secret `HACKAGE_API_TOKEN`, and skips itself while that secret is
not set. It never uploads a version that is on Hackage already, and it uploads exactly the files of the GitHub release
(checked against their `SHA256SUMS`). The package name `exponentialcms-client` was free on Hackage on 2026-12-16.

**State (2026-12-16): waiting for the owner.** 0.0.1 is a GitHub release; Hackage is skipped until the token is set.

## 1. The account (hackage.haskell.org)

1. Register at <https://hackage.haskell.org/users/register-request> with the address that is to own the package, and
   confirm the address.
2. A new account cannot upload until it is in the **uploaders** group. Ask the Hackage trustees for it: write to
   <admin@hackage.haskell.org> from the account's address, naming the account and the package
   (`exponentialcms-client`, <https://github.com/se7enxweb/exponentialcms-client-haskell>). This takes a few days.

## 2. The API token

Once the account can upload: <https://hackage.haskell.org/user/> + your user name + `/manage`, **Authentication
tokens**, **Create token**, description `exponentialcms-client-haskell release`. Copy the token once; Hackage does not
show it again.

Keep a copy root-only on the servers, as the other registry keys are kept:

```sh
install -d -m 0700 /root/.config/hackage
install -m 0600 /dev/stdin /root/.config/hackage/exponentialcms-upload.token   # paste the token, then Ctrl-D
```

## 3. The repository secret

```sh
gh secret set HACKAGE_API_TOKEN -R se7enxweb/exponentialcms-client-haskell < /root/.config/hackage/exponentialcms-upload.token
```

(or GitHub, the repository, **Settings**, **Secrets and variables**, **Actions**, **New repository secret**.)

## 4. Publish the versions released before

Actions, **Release**, **Run workflow**, tag `v0.0.1` (and every later tag released before step 3). The GitHub job sees
the release exists and leaves it unchanged; the Hackage job uploads the package and its documentation from the
release: <https://hackage.haskell.org/package/exponentialcms-client>. Every later tag is published by itself.

An upload to Hackage is permanent (a version can be deprecated, never replaced or removed); the next fix is the next
version.

## Afterwards

- More maintainers: on the package page, **maintainers** (`/package/exponentialcms-client/maintainers/edit`), add a
  second account, so the package does not depend on one sign-in.
- Stackage (optional): add `exponentialcms-client` under your name to `build-constraints.yaml` of
  <https://github.com/commercialhaskell/stackage> with a pull request.
- A token that leaked: revoke it on the account's manage page, create a new one and repeat step 3.
