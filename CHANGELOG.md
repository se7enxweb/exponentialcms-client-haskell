# Changelog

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
