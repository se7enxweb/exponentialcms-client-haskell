# Changelog

## 0.0.2

- Updated: The client is generated from the kernel's core contract `share/api/exponential-core.openapi.json`
  (schema `32822b8b68a6`, published by se7enxweb/exponential since `d867300022`, before `da5fb4df49c5`), the read API with the editorial, media and access feature sets. The scripts take
  `CONTRACT=core|extended` (default core).
- Added: The operations of the editorial, media and access feature sets: drafts, versions, diff, locks, locations,
  translations, approval, scheduling, preview tokens, uploads, image aliases and focal points, access checks.
- Updated: `GET /resolve` takes `urlAlias`; `path` is deprecated and still accepted.
- Updated: `Content` is one object schema instead of an `allOf`, every cacheable GET takes `If-None-Match`, and eztags
  fields carry `<field>_tags`.
- Added: `scripts/generate.py` generates every operation of the contract, GET, POST, PUT, PATCH and DELETE: a JSON request body is the record of its schema (`Maybe` when optional; a request record leaves out what is `Nothing`), sent as `application/json`; a list parameter is a list, sent comma separated. `RawRequest` carries the body (`rawRequestBody`).
- Added: `resolve` sends the address as `urlAlias` and as the deprecated `path`, so that older kernels that require `path` still answer.
- Updated: `Content` is its own record (`contentName`, `contentFields` ...) instead of a synonym of `ContentBase`; `field` takes a `Content`. When two records give one field name, the record with the longer name keeps it and the other's gets a `'` (`contentClassIdentifier'` of `Content`).
- Updated: The generator reads the validation keywords, a `oneOf` of several shapes and a list of types (as `Value`), an object of typed values (as a `KeyMap`), and numbers an inline schema whose name is taken.

## 0.0.1

- Added: The Haskell client of the content REST API `/api/content/v1`, generated from the kernel's core contract
  (OpenAPI 3.1, schema da5fb4df49c5): a record with aeson instances (Generic deriving, with the JSON names of the
  contract) for every schema, a sum type for every enum that keeps an unknown value, and a function for every
  operation, each with a `WithMeta` variant that gives the headers of the answer.
- Added: Requests on http-client and http-client-tls through a replaceable transport, with a client record (base URL,
  language, image aliases, bearer token or API key, user agent); `IO (Either Error a)` with the RFC 9457 problem
  details of the API, `Retry-After`, and 304 for `If-None-Match`.
- Added: The example program `exponentialcms-children` (cabal flag `examples`).
- Added: CI validates the contract, checks that the generated client is current, builds and tests with cabal on GHC
  9.4 to 9.12 and with stack on the Stackage LTS 22, builds the Haddock documentation, runs `cabal check` and builds
  the source package; the Contract workflow regenerates the client from the kernel's current contract and opens a
  pull request; the Release workflow publishes a tag to GitHub releases and, with the token, to Hackage.
