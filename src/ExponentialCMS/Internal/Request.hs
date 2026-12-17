{-# LANGUAGE OverloadedStrings #-}
{-# LANGUAGE ScopedTypeVariables #-}

-- | Runs an operation of the generated API: builds the URL and the headers, sends the request through the
-- client's 'Transport' and reads the answer. Internal: its interface may change in any version.
module ExponentialCMS.Internal.Request
  ( Operation (..)
  , perform
  , buildUrl
  , readMeta
  , showInt
  , showBool
  , commaList
  ) where

import Control.Exception (IOException, catch)
import Data.Aeson (FromJSON, Value (Object), eitherDecode, encode, fromJSON)
import qualified Data.Aeson as Aeson
import qualified Data.Aeson.KeyMap as KM
import qualified Data.ByteString.Builder as BB
import qualified Data.ByteString.Lazy as LBS
import Data.Maybe (mapMaybe)
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import qualified Data.Text.Read as TR
import ExponentialCMS.Types
import qualified Network.HTTP.Client as HTTP
import qualified Network.HTTP.Types.URI as URI

-- | One operation of the contract with its parameters, as the generated API describes it.
data Operation = Operation
  { operationId :: !Text
  , operationMethod :: !Text
  , operationPath :: ![Text]
  -- ^ The path segments below the base URL, not encoded yet.
  , operationQuery :: ![(Text, Maybe Text)]
  , operationHeaders :: ![(Text, Maybe Text)]
  , operationAcceptsLanguage :: !Bool
  , operationAcceptsImageAliases :: !Bool
  , operationBody :: !(Maybe Value)
  -- ^ The JSON request body, sent as @application\/json@.
  }

accept :: Text
accept = "application/json, application/problem+json"

-- | A parameter value as the API reads it.
showInt :: Int -> Text
showInt = T.pack . show

-- | A list parameter as the API reads it: comma separated (style form, explode false).
commaList :: (a -> Text) -> [a] -> Text
commaList render = T.intercalate "," . map render

-- | A parameter value as the API reads it.
showBool :: Bool -> Text
showBool b = if b then "true" else "false"

-- | The complete URL of an operation: the base URL, the encoded path segments and the query, with the
-- client's language and image aliases where the operation takes them and the parameters set none.
buildUrl :: Client -> Operation -> Text
buildUrl client op =
  T.dropWhileEnd (== '/') (clientBaseUrl client)
    <> utf8 (BB.toLazyByteString (URI.encodePathSegments (operationPath op)))
    <> utf8 (BB.toLazyByteString (URI.renderQueryText True query))
  where
    utf8 = TE.decodeUtf8 . LBS.toStrict
    query = mapMaybe (\(name, value) -> fmap (\v -> (name, Just v)) value) (map withDefault (operationQuery op))
    withDefault (name, Nothing)
      | name == "lang" && operationAcceptsLanguage op = (name, clientLanguage client)
      | name == "imageAliases" && operationAcceptsImageAliases op = (name, clientImageAliases client)
    withDefault entry = entry

requestHeaders :: Client -> Operation -> [(Text, Text)]
requestHeaders client op =
  [("Accept", accept), ("User-Agent", clientUserAgent client)]
    <> maybe [] (\token -> [("Authorization", "Bearer " <> token)]) (clientToken client)
    <> maybe [] (const [("Content-Type", "application/json")]) (operationBody op)
    <> mapMaybe (\(name, value) -> fmap ((,) name) value) (operationHeaders op)

-- | Sends the operation and reads its answer as the type of the contract.
perform :: forall a. FromJSON a => Client -> Operation -> IO (Either Error (Response a))
perform client op = do
  let request =
        RawRequest
          { rawMethod = operationMethod op
          , rawUrl = buildUrl client op
          , rawRequestHeaders = requestHeaders client op
          , rawRequestBody = fmap encode (operationBody op)
          }
  outcome <-
    fmap Right (clientTransport client request)
      `catch` (\(e :: HTTP.HttpException) -> pure (Left (show e)))
      `catch` (\(e :: IOException) -> pure (Left (show e)))
  pure $ case outcome of
    Left detail -> Left (TransportError (operationId op) detail)
    Right raw -> interpret op raw

interpret :: FromJSON a => Operation -> RawResponse -> Either Error (Response a)
interpret op raw
  | status >= 200 && status < 300 = case eitherDecode (rawBody raw) of
      Right value -> Right (Response value meta)
      Left detail -> Left (DecodeError (operationId op) detail meta)
  | status == 304 = Left (NotModified (operationId op) meta)
  | otherwise =
      Left
        ApiError
          { errorOperation = operationId op
          , errorStatus = status
          , errorProblem = problem
          , errorRetryAfter = header "retry-after" meta >>= nonNegative
          , errorBody = rawBody raw
          , errorMeta = meta
          }
  where
    status = rawStatus raw
    meta = readMeta raw
    problem = case eitherDecode (rawBody raw) of
      Right (Object o) | KM.member "title" o -> case fromJSON (Object o) of
        Aeson.Success p -> Just p
        Aeson.Error _ -> Nothing
      _ -> Nothing

-- | The headers of an answer that a client reads.
readMeta :: RawResponse -> Meta
readMeta raw =
  Meta
    { metaStatus = rawStatus raw
    , metaEtag = get "etag"
    , metaSchema = get "x-exponential-schema"
    , metaCacheTags = maybe [] (filter (not . T.null) . T.split (\c -> c == ',' || c == ' ')) (get "x-exponential-cache-tags")
    , metaRequestId = get "x-request-id"
    , metaRateLimitRemaining = get "x-ratelimit-remaining" >>= nonNegative
    , metaHeaders = headers
    }
  where
    headers = [(T.toLower name, value) | (name, value) <- rawResponseHeaders raw]
    get name = lookup name headers

nonNegative :: Text -> Maybe Int
nonNegative text = case TR.decimal (T.strip text) of
  Right (n, rest) | T.null rest -> Just n
  _ -> Nothing
