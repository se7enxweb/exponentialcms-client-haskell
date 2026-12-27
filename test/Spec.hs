{-# LANGUAGE OverloadedStrings #-}

module Main (main) where

import Data.Aeson (decode, encode)
import qualified Data.ByteString.Lazy as LBS
import qualified Data.ByteString.Lazy.Char8 as LBS8
import Data.IORef (IORef, newIORef, readIORef, writeIORef)
import Data.Text (Text)
import qualified Data.Text as T
import Data.Time (UTCTime (..), fromGregorian)
import ExponentialCMS
import Test.Hspec

-- | A client whose transport answers with the given response and keeps the request it was given.
stubbed :: RawResponse -> IO (Client, IORef (Maybe RawRequest))
stubbed answer = do
  seen <- newIORef Nothing
  let transport request = writeIORef seen (Just request) >> pure answer
      client =
        (mkClient transport "https://www.example.com/api/content/v1/")
          { clientLanguage = Just "eng-GB"
          , clientToken = Just "expk_test"
          }
  pure (client, seen)

ok :: LBS.ByteString -> RawResponse
ok = RawResponse 200 [("ETag", "\"abc\""), ("X-Exponential-Schema", schemaHash), ("Content-Type", "application/json")]

fixture :: FilePath -> IO LBS.ByteString
fixture name = LBS.readFile ("test/fixtures/" <> name)

sent :: IORef (Maybe RawRequest) -> IO RawRequest
sent ref = readIORef ref >>= maybe (expectationFailure "no request was sent" >> fail "no request") pure

expectRight :: Show e => Either e a -> IO a
expectRight = either (\e -> expectationFailure (show e) >> fail "Left") pure

expectLeft :: Show a => Either e a -> IO e
expectLeft = either pure (\a -> expectationFailure ("Right " <> show a) >> fail "Right")

problem :: Int -> Text -> LBS.ByteString
problem status code =
  LBS8.pack
    ( "{\"type\":\"about:blank\",\"title\":\"Problem\",\"status\":"
        <> show status
        <> ",\"code\":\""
        <> T.unpack code
        <> "\",\"detail\":\"what happened\",\"requestId\":\"r-1\"}"
    )

main :: IO ()
main = hspec $ do
  describe "the generated contract" $ do
    it "has every operation and the schema hash" $ do
      mapM_ (\op -> operations `shouldSatisfy` elem op) ["getContent", "listChildren", "search", "getVersion"]
      T.length schemaHash `shouldBe` 12

    it "decodes and encodes a content without losing anything" $ do
      body <- fixture "content.json"
      content <- maybe (expectationFailure "no content" >> fail "decode") pure (decode body :: Maybe Content)
      decode (encode content) `shouldBe` Just content

    it "keeps an enum value it does not know" $ do
      decode "\"teapot\"" `shouldBe` Just (ProblemCodeUnknown "teapot")
      decode "\"not_found\"" `shouldBe` Just ProblemCodeNotFound
      problemCodeToText ProblemCodeRateLimited `shouldBe` "rate_limited"
      map sortToText [SortPublished, SortClassIdentifier] `shouldBe` ["PUBLISHED", "CLASS_IDENTIFIER"]

  describe "getContent" $ do
    it "sends the path, the client's language, the token and the headers, and decodes the content" $ do
      (client, seen) <- fixture "content.json" >>= stubbed . ok
      content <- getContent client 57 defaultGetContentParams >>= expectRight
      contentName content `shouldBe` "Hello"
      contentLanguages content `shouldBe` ["eng-GB", "ger-DE"]
      fmap locationId (contentLocation content) `shouldBe` Just 59
      contentPublished content `shouldBe` Just (UTCTime (fromGregorian 2026 12 4) 36000)
      request <- sent seen
      rawMethod request `shouldBe` "GET"
      rawUrl request `shouldBe` "https://www.example.com/api/content/v1/content/57?lang=eng-GB"
      lookup "Authorization" (rawRequestHeaders request) `shouldBe` Just "Bearer expk_test"
      lookup "Accept" (rawRequestHeaders request) `shouldBe` Just "application/json, application/problem+json"
      lookup "User-Agent" (rawRequestHeaders request) `shouldBe` Just defaultUserAgent
      lookup "If-None-Match" (rawRequestHeaders request) `shouldBe` Nothing

    it "gives the headers with WithMeta" $ do
      body <- fixture "content.json"
      let answer = (ok body) {rawResponseHeaders = rawResponseHeaders (ok body) <> [("X-Exponential-Cache-Tags", "content-57, location-59"), ("X-RateLimit-Remaining", "99"), ("X-Request-Id", "r-2")]}
      (client, _) <- stubbed answer
      response <- getContentWithMeta client 57 defaultGetContentParams >>= expectRight
      let meta = responseMeta response
      metaEtag meta `shouldBe` Just "\"abc\""
      metaCacheTags meta `shouldBe` ["content-57", "location-59"]
      metaRateLimitRemaining meta `shouldBe` Just 99
      metaRequestId meta `shouldBe` Just "r-2"
      header "content-type" meta `shouldBe` Just "application/json"
      schemaMatches meta `shouldBe` True

    it "sends If-None-Match and reports 304 as NotModified" $ do
      (client, seen) <- stubbed (RawResponse 304 [("ETag", "\"abc\"")] "")
      err <- getContent client 57 defaultGetContentParams {getContentIfNoneMatch = Just "\"abc\""} >>= expectLeft
      isNotModified err `shouldBe` True
      request <- sent seen
      lookup "If-None-Match" (rawRequestHeaders request) `shouldBe` Just "\"abc\""

    it "reads the fields of a content as types of the contract" $ do
      (client, _) <- fixture "content.json" >>= stubbed . ok
      content <- getContent client 57 defaultGetContentParams >>= expectRight
      image <- expectRight (field "image" content :: Either String (Maybe Image))
      fmap imageWidth image `shouldBe` Just (Just 800)
      fmap (map imageVariationAlias . imageVariations) image `shouldBe` Just ["large"]
      related <- expectRight (field "related" content :: Either String (Maybe [ContentReference]))
      fmap (map contentReferenceId) related `shouldBe` Just [60]
      intro <- expectRight (field "intro" content :: Either String (Maybe RichText))
      fmap richTextText intro `shouldBe` Just (Just "Hi")
      let tags = maybe [] richTextCustomTags intro
          nested = concatMap richTextCustomTagChildren tags
      map richTextCustomTagName tags `shouldBe` ["factbox"]
      map richTextCustomTagAttributeValue (concatMap richTextCustomTagAttributes tags) `shouldBe` [Just "Facts"]
      map richTextCustomTagName nested `shouldBe` ["note"]
      map richTextCustomTagTag nested `shouldBe` [Nothing]
      map richTextCustomTagText nested `shouldBe` [Just "Nested"]
      (field "empty" content :: Either String (Maybe Image)) `shouldBe` Right Nothing
      (field "missing" content :: Either String (Maybe Image)) `shouldBe` Right Nothing
      either (const True) (const False) (field "title" content :: Either String (Maybe Image)) `shouldBe` True

  describe "the parameters" $ do
    it "sends the optional parameters in the order of the contract, enums as the API writes them" $ do
      (client, seen) <- fixture "page.json" >>= stubbed . ok
      page <-
        listChildren
          client
          2
          defaultListChildrenParams
            { listChildrenLang = Just "ger-DE"
            , listChildrenLimit = Just 10
            , listChildrenSort = Just SortPublished
            , listChildrenOrder = Just OrderDesc
            }
          >>= expectRight
      length (contentPageItems page) `shouldSatisfy` (> 0)
      request <- sent seen
      rawUrl request
        `shouldBe` "https://www.example.com/api/content/v1/locations/2/children?lang=ger-DE&limit=10&sort=PUBLISHED&order=DESC"

    it "sends the client's image aliases where the operation takes them" $ do
      (base, seen) <- fixture "page.json" >>= stubbed . ok
      let client = base {clientLanguage = Nothing, clientImageAliases = Just "large,small"}
      _ <- search client "news" defaultSearchParams {searchClass = Just "article"} >>= expectRight
      request <- sent seen
      rawUrl request `shouldBe` "https://www.example.com/api/content/v1/search?q=news&class=article&imageAliases=large%2Csmall"

    it "encodes path segments and query values" $ do
      (client, seen) <- fixture "content.json" >>= stubbed . ok
      _ <- getContentByRemoteId client "a b/c" defaultGetContentByRemoteIdParams >>= expectRight
      sent seen >>= (`shouldBe` "https://www.example.com/api/content/v1/content/remote/a%20b%2Fc?lang=eng-GB") . rawUrl
      _ <- resolve client "/news/hello" >>= expectRight
      sent seen >>= (`shouldBe` "https://www.example.com/api/content/v1/resolve?urlAlias=%2Fnews%2Fhello&path=%2Fnews%2Fhello&lang=eng-GB") . rawUrl

    it "sends a list parameter comma separated" $ do
      (client, seen) <- stubbed (ok "{\"items\":[]}")
      _ <- accessCheck client ["content/read", "content/edit"] defaultAccessCheckParams >>= expectRight
      request <- sent seen
      rawMethod request `shouldBe` "GET"
      rawUrl request `shouldBe` "https://www.example.com/api/content/v1/access/check?functions=content%2Fread%2Ccontent%2Fedit"
      rawRequestBody request `shouldBe` Nothing

  describe "a write" $ do
    it "sends the method and the JSON body" $ do
      (client, seen) <- stubbed (ok "{\"status\":\"DONE\",\"contentId\":57,\"nodeId\":59,\"version\":null}")
      moved <- editorialLocationMove client 59 (EditorialLocationMoveRequest 2) >>= expectRight
      editorialContentResultNodeId moved `shouldBe` Just 59
      editorialContentResultStatus moved `shouldBe` EditorialContentResultStatusDone
      request <- sent seen
      rawMethod request `shouldBe` "POST"
      rawUrl request `shouldBe` "https://www.example.com/api/content/v1/editorial/locations/59/move"
      rawRequestBody request `shouldBe` Just "{\"newParentNodeId\":2}"
      lookup "Content-Type" (rawRequestHeaders request) `shouldBe` Just "application/json"

    it "reads the problem details of a refused write" $ do
      (client, _) <- stubbed (RawResponse 403 [("Content-Type", "application/problem+json")] (problem 403 "forbidden"))
      err <- editorialLocationMove client 59 (EditorialLocationMoveRequest 2) >>= expectLeft
      errorStatus err `shouldBe` 403
      fmap problemCode (errorProblem err) `shouldBe` Just ProblemCodeForbidden

    it "sends no language to an operation that takes none" $ do
      (client, seen) <- fixture "version.json" >>= stubbed . ok
      version <- getVersion client defaultGetVersionParams >>= expectRight
      versionGraphqlEnabled (versionGraphql version) `shouldBe` True
      versionClasses version `shouldBe` 95
      sent seen >>= (`shouldBe` "https://www.example.com/api/content/v1/version") . rawUrl

  describe "errors" $ do
    it "reads the problem details of a 404" $ do
      (client, _) <- stubbed (RawResponse 404 [("Content-Type", "application/problem+json")] (problem 404 "not_found"))
      err <- getContent client 1 defaultGetContentParams >>= expectLeft
      isNotFound err `shouldBe` True
      errorStatus err `shouldBe` 404
      fmap problemCode (errorProblem err) `shouldBe` Just ProblemCodeNotFound
      fmap problemRequestId (errorProblem err) `shouldBe` Just (Just "r-1")
      errorHttpStatus err `shouldBe` Just 404

    it "reads Retry-After of a 429" $ do
      (client, _) <- stubbed (RawResponse 429 [("Retry-After", "30")] (problem 429 "rate_limited"))
      err <- listClasses client defaultListClassesParams >>= expectLeft
      isRateLimited err `shouldBe` True
      errorRetryAfter err `shouldBe` Just 30

    it "keeps a body that is no problem" $ do
      (client, _) <- stubbed (RawResponse 502 [] "Bad Gateway")
      err <- listClasses client defaultListClassesParams >>= expectLeft
      errorStatus err `shouldBe` 502
      errorProblem err `shouldBe` Nothing
      errorBody err `shouldBe` "Bad Gateway"

    it "reports an answer that is not the contract's JSON" $ do
      (client, _) <- stubbed (ok "{\"id\":\"not a number\"}")
      err <- getContent client 1 defaultGetContentParams >>= expectLeft
      case err of
        DecodeError {} -> pure ()
        other -> expectationFailure (show other)

    it "reports a failed connection" $ do
      let client = mkClient (\_ -> ioError (userError "connection refused")) "https://www.example.com/api/content/v1"
      err <- getVersion client defaultGetVersionParams >>= expectLeft
      case err of
        TransportError {errorOperation = op} -> op `shouldBe` "getVersion"
        other -> expectationFailure (show other)

  describe "the client" $
    it "never shows its token" $ do
      (client, _) <- stubbed (ok "{}")
      show client `shouldNotContain` "expk_test"
