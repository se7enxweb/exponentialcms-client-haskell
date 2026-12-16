# exponentialcms-client (Haskell)

The Haskell client of the [Exponential](https://github.com/se7enxweb/exponential) content REST API
(`/api/content/v1`), generated from the kernel's headless contract: the OpenAPI 3.1 document every installation serves
at `/api/openapi.json` and the kernel keeps as `share/api/exponential-core.openapi.json` (copied to `schema/`, with
its source commit and schema hash in `schema/SOURCE.json`).

On [http-client](https://hackage.haskell.org/package/http-client) and
[http-client-tls](https://hackage.haskell.org/package/http-client-tls); a record with aeson instances (Generic
deriving) for every schema; `IO (Either Error a)` everywhere, with the RFC 9457 problem details of the API; ETags for
conditional requests; and a transport you can replace, so your tests need no server.

Nothing in `src/ExponentialCMS/Models.hs` and `src/ExponentialCMS/API.hs` is written by hand: `scripts/generate.sh`
generates them from the contract, and CI fails when the committed code differs from what the contract generates. The
Contract workflow takes the kernel's current contract every day, validates it as OpenAPI 3.1, regenerates the client
and opens a pull request.

## Install

In the `build-depends` of your `.cabal` file (or `dependencies` of `package.yaml`):

```cabal
build-depends: exponentialcms-client ^>=0.0.1
```

GHC 9.4 or later. CI builds and tests GHC 9.4, 9.6, 9.8, 9.10 and 9.12 with cabal, and the Stackage LTS 22 with
stack.

## Use

```haskell
{-# LANGUAGE OverloadedStrings #-}
import qualified ExponentialCMS as Exp

main :: IO ()
main = do
  base <- Exp.newClient "https://www.example.com/api/content/v1"
  let client = base {Exp.clientLanguage = Just "eng-GB", Exp.clientToken = Just "expk_..."}

  Right page <-
    Exp.listChildren client 2 Exp.defaultListChildrenParams
      {Exp.listChildrenLimit = Just 10, Exp.listChildrenSort = Just Exp.SortPublished}
  mapM_ (print . Exp.contentBaseName) (Exp.contentPageItems page)

  answer <- Exp.getContent client 57 Exp.defaultGetContentParams
  case answer of
    Right content -> do
      print (Exp.contentBaseName content)
      case Exp.field "image" content of
        Right (Just image) -> print (Exp.imageUrl image)
        _ -> pure ()
    Left err
      | Exp.isNotFound err -> putStrLn "not there, or not readable"
      | otherwise -> print err
```

- Every operation of the contract is a function of `ExponentialCMS.API`: the client, the required parameters, and
  (when the operation has optional ones) a record of them that starts from its `default...Params`
  (`listChildrenLimit`, `listChildrenCursor`, `listChildrenSort`, `getContentLang`, `getContentImageAliases`,
  `getContentIfNoneMatch` ...). Enum parameters are sum types (`SortPublished`, `OrderDesc`).
- The `...WithMeta` variant of each function gives `Response {responseValue, responseMeta}`; the `Meta` has
  `metaEtag`, `metaSchema` (`X-Exponential-Schema`), `metaCacheTags`, `metaRequestId`, `metaRateLimitRemaining` and
  every header (`header "name" meta`).
- The client keeps the base URL, the language and image aliases every request reads unless its parameters set their
  own, the bearer token (a personal API key `expk_...` or an OAuth2 access token; without one the requests run as the
  anonymous user; `show` never shows it), the user agent and the transport. `newClient` sends with a new TLS
  connection manager and a timeout of 30 seconds; `mkClient (httpTransport manager)` shares one.
- An error is a value of `Error`: `ApiError` with the status, the `Problem` (`problemCode`, `problemTitle`,
  `problemDetail`, `problemRequestId`) when the body was one, `errorRetryAfter` and the body; `NotModified` (304);
  `DecodeError`; `TransportError`. `isNotFound`, `isRateLimited` and `isNotModified` answer the usual questions. It is
  an `Exception` too, for `either throwIO pure`.
- The fields of a content are its JSON values keyed by the attribute identifier (`contentBaseFields`); `field` reads
  one as a type of the contract (`Image`, `RichText`, `[ContentReference]` ...).
- Dates and times are `UTCTime`s; enum values the client knows are constructors, and a value a newer installation
  sends stays as `...Unknown text`.

### ETags

```haskell
Right response <- Exp.getContentWithMeta client 57 Exp.defaultGetContentParams
let etag = Exp.metaEtag (Exp.responseMeta response)
again <- Exp.getContent client 57 Exp.defaultGetContentParams {Exp.getContentIfNoneMatch = etag}
let content = either (const (Exp.responseValue response)) id again -- NotModified: still current
```

### Tests of your own

A `Transport` is a function from the request to the answer; a test answers itself:

```haskell
let client = Exp.mkClient (\_request -> pure (Exp.RawResponse 200 [] "{\"api\":1, ...}")) "https://www.example.com/api/content/v1"
```

The example lists the content below a location, page by page:

```sh
cabal run -f examples exponentialcms-children -- https://www.example.com/api/content/v1 2 eng-GB
```

Every answer carries the server's schema hash; `schemaMatches meta` compares it with `schemaHash`, the hash this
client was generated from, to know when the client should be regenerated.

The documentation is on [Hackage](https://hackage.haskell.org/package/exponentialcms-client).

## Your own classes

This client covers the kernel's core contract: the operations and value types every installation has. A class's
content comes as `ContentBase` with its fields as JSON values. For records of your site's own classes, point the
generator at its document: `scripts/generate.sh` with `schema/exponential-core.openapi.json` replaced by
`https://www.example.com/api/openapi.json`.

## Other clients

The same contract, generated for other platforms. The contract itself is described in the
[headless guides](https://github.com/se7enxweb/exponential/tree/main/doc/eng-us/headless) and on
[eZpedia](https://ezpedia.exponential.earth/en/exp/headless).

- Go: [github.com/se7enxweb/exponentialcms-client-go](https://pkg.go.dev/github.com/se7enxweb/exponentialcms-client-go)
- TypeScript: [@exponentialcms/client-typescript](https://www.npmjs.com/package/@exponentialcms/client-typescript) on npm
- Python: [exponentialcms-client](https://pypi.org/project/exponentialcms-client/) on PyPI
- Rust: [exponentialcms-client](https://crates.io/crates/exponentialcms-client) on crates.io
- Ruby: [exponentialcms-client](https://rubygems.org/gems/exponentialcms-client) on RubyGems
- Elixir and Erlang: [exponentialcms_client](https://hex.pm/packages/exponentialcms_client) on Hex
- Kotlin and Java: [earth.exponential:exponentialcms-client](https://central.sonatype.com/artifact/earth.exponential/exponentialcms-client) on Maven Central
- .NET: [ExponentialCMS.Client](https://www.nuget.org/packages/ExponentialCMS.Client) on NuGet
- Lua: [exponentialcms-client-lua](https://github.com/se7enxweb/exponentialcms-client-lua), for OpenResty, plain Lua and Neovim
- Dart and Flutter: [exponentialcms_client](https://pub.dev/packages/exponentialcms_client) on pub.dev
- PHP: [se7enxweb/exponentialcms-client-php](https://packagist.org/packages/se7enxweb/exponentialcms-client-php) on Packagist
- Swift and Objective-C: [exponentialcms-client-swift](https://swiftpackageindex.com/se7enxweb/exponentialcms-client-swift) for Swift Package Manager
- C++/Qt (KDE): [exponentialcms-client-qt](https://github.com/se7enxweb/exponentialcms-client-qt)
- Vala/GObject (GNOME): [exponentialcms-client-vala](https://github.com/se7enxweb/exponentialcms-client-vala)
- Haiku: [exponentialcms-client-haiku](https://github.com/se7enxweb/exponentialcms-client-haiku), native C++ on the Network Kit
- Amiga: [exponentialcms-client-amiga](https://github.com/se7enxweb/exponentialcms-client-amiga), AmigaOS 3.x, 4.x and MorphOS

## Versions

The first version is 0.0.1 (`version` in `exponentialcms-client.cabal`). A version is a tag `v<version>` on `main`;
a published version is never changed or replaced. The supported GHC (9.4) only moves up in a new version.

## Licensing

MIT OR LGPL-2.1-or-later OR GPL-2.0-or-later, at your choice. See
[LICENSING.md](https://github.com/se7enxweb/exponentialcms-client-haskell/blob/main/LICENSING.md).
