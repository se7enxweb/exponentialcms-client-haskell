{-# LANGUAGE OverloadedStrings #-}

-- | The client, the answer with its headers, and the errors of the Exponential content REST API.
module ExponentialCMS.Types
  ( -- * The client
    Client (..)
  , Transport
  , RawRequest (..)
  , RawResponse (..)

    -- * Answers
  , Response (..)
  , Meta (..)
  , header

    -- * Errors
  , Error (..)
  , errorHttpStatus
  , isNotFound
  , isRateLimited
  , isNotModified
  ) where

import Control.Exception (Exception)
import qualified Data.ByteString.Lazy as LBS
import Data.Text (Text)
import qualified Data.Text as T
import ExponentialCMS.Models (Problem (..), ProblemCode (..))

-- | A request as the 'Transport' sends it: the method, the complete URL, the headers and the body.
data RawRequest = RawRequest
  { rawMethod :: !Text
  , rawUrl :: !Text
  , rawRequestHeaders :: ![(Text, Text)]
  , rawRequestBody :: !(Maybe LBS.ByteString)
  -- ^ The JSON request body, with its @Content-Type@ in the headers.
  }
  deriving (Show, Eq)

-- | An answer as the 'Transport' gives it: the status, the headers (names in lower case) and the body.
data RawResponse = RawResponse
  { rawStatus :: !Int
  , rawResponseHeaders :: ![(Text, Text)]
  , rawBody :: !LBS.ByteString
  }
  deriving (Show, Eq)

-- | What sends a request and gives its answer. 'ExponentialCMS.Client.httpTransport' sends it with
-- http-client (TLS through http-client-tls); a test sends it nowhere and answers itself. A transport
-- signals a failure with an 'Control.Exception.IOException' or an http-client @HttpException@; every
-- operation turns them into a 'TransportError'.
type Transport = RawRequest -> IO RawResponse

-- | The client of one installation. Make one with 'ExponentialCMS.Client.newClient' (or
-- 'ExponentialCMS.Client.mkClient' with a 'Transport' of your own) and change the rest with a record update.
data Client = Client
  { clientBaseUrl :: !Text
  -- ^ The base URL of the API, for example @https:\/\/www.example.com\/api\/content\/v1@.
  , clientLanguage :: !(Maybe Text)
  -- ^ The language (@eng-GB@) every operation that takes one reads, unless its parameters set their own.
  , clientImageAliases :: !(Maybe Text)
  -- ^ The image aliases (comma separated) every operation that takes them lists, unless its parameters set their own.
  , clientToken :: !(Maybe Text)
  -- ^ The bearer token: a personal API key (@expk_...@) or an OAuth2 access token. Without one the
  -- requests run as the anonymous user.
  , clientUserAgent :: !Text
  -- ^ The User-Agent header.
  , clientTransport :: Transport
  -- ^ What sends the requests.
  }

-- | Never shows the token.
instance Show Client where
  show client =
    "Client {clientBaseUrl = "
      <> show (clientBaseUrl client)
      <> ", clientLanguage = "
      <> show (clientLanguage client)
      <> ", clientImageAliases = "
      <> show (clientImageAliases client)
      <> ", clientToken = "
      <> maybe "Nothing" (const "Just <hidden>") (clientToken client)
      <> ", clientUserAgent = "
      <> show (clientUserAgent client)
      <> "}"

-- | The headers of an answer that a client reads.
data Meta = Meta
  { metaStatus :: !Int
  -- ^ The HTTP status.
  , metaEtag :: !(Maybe Text)
  -- ^ @ETag@: give it back as @If-None-Match@ to get 304 while the answer is current.
  , metaSchema :: !(Maybe Text)
  -- ^ @X-Exponential-Schema@: the schema hash of the installation.
  , metaCacheTags :: ![Text]
  -- ^ @X-Exponential-Cache-Tags@.
  , metaRequestId :: !(Maybe Text)
  -- ^ @X-Request-Id@.
  , metaRateLimitRemaining :: !(Maybe Int)
  -- ^ @X-RateLimit-Remaining@.
  , metaHeaders :: ![(Text, Text)]
  -- ^ Every header of the answer, names in lower case.
  }
  deriving (Show, Eq)

-- | An answer with its headers.
data Response a = Response
  { responseValue :: !a
  , responseMeta :: !Meta
  }
  deriving (Show, Eq)

instance Functor Response where
  fmap f (Response value meta) = Response (f value) meta

-- | The first value of a header, by its name in any case.
header :: Text -> Meta -> Maybe Text
header name meta = lookup (T.toLower name) (metaHeaders meta)

-- | Why an operation failed.
data Error
  = -- | The API answered with an error status; 'errorProblem' has its RFC 9457 problem details when the
    -- body was one.
    ApiError
      { errorOperation :: !Text
      , errorStatus :: !Int
      , errorProblem :: !(Maybe Problem)
      , errorRetryAfter :: !(Maybe Int)
      -- ^ @Retry-After@ in seconds (429).
      , errorBody :: !LBS.ByteString
      , errorMeta :: !Meta
      }
  | -- | 304: the answer of the given @If-None-Match@ is still current.
    NotModified
      { errorOperation :: !Text
      , errorMeta :: !Meta
      }
  | -- | The answer was not the JSON the contract describes.
    DecodeError
      { errorOperation :: !Text
      , errorDetail :: !String
      , errorMeta :: !Meta
      }
  | -- | No answer: the connection, TLS or a timeout failed.
    TransportError
      { errorOperation :: !Text
      , errorDetail :: !String
      }
  deriving (Show, Eq)

instance Exception Error

-- | The HTTP status of an error, when there was an answer.
errorHttpStatus :: Error -> Maybe Int
errorHttpStatus err = case err of
  ApiError {errorStatus = status} -> Just status
  NotModified {errorMeta = meta} -> Just (metaStatus meta)
  DecodeError {errorMeta = meta} -> Just (metaStatus meta)
  TransportError {} -> Nothing

-- | 404, or the problem code @not_found@: the content is not there, or not readable for this client.
isNotFound :: Error -> Bool
isNotFound err = case err of
  ApiError {errorStatus = status, errorProblem = problem} ->
    status == 404 || fmap problemCode problem == Just ProblemCodeNotFound
  _ -> False

-- | 429, or the problem code @rate_limited@: wait 'errorRetryAfter' seconds.
isRateLimited :: Error -> Bool
isRateLimited err = case err of
  ApiError {errorStatus = status, errorProblem = problem} ->
    status == 429 || fmap problemCode problem == Just ProblemCodeRateLimited
  _ -> False

-- | 304: the answer of the given @If-None-Match@ is still current.
isNotModified :: Error -> Bool
isNotModified NotModified {} = True
isNotModified _ = False
