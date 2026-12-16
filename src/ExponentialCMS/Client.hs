{-# LANGUAGE OverloadedStrings #-}

-- | Making a client, and reading what the API answers: the fields of a content, the headers, the errors.
--
-- > import qualified ExponentialCMS as Exp
-- >
-- > main :: IO ()
-- > main = do
-- >   base <- Exp.newClient "https://www.example.com/api/content/v1"
-- >   let client = base {Exp.clientLanguage = Just "eng-GB"}
-- >   answer <- Exp.listChildren client 2 Exp.defaultListChildrenParams {Exp.listChildrenLimit = Just 10}
-- >   case answer of
-- >     Right page -> mapM_ (print . Exp.contentBaseName) (Exp.contentPageItems page)
-- >     Left err -> print err
module ExponentialCMS.Client
  ( -- * Making a client
    newClient
  , mkClient
  , httpTransport
  , defaultUserAgent
  , clientVersion

    -- * Fields of a content
  , field

    -- * The schema
  , schemaMatches

    -- * Re-exported
  , module ExponentialCMS.Types
  ) where

import Data.Aeson (FromJSON, Value (Null), parseJSON)
import qualified Data.Aeson.Key as Key
import qualified Data.Aeson.KeyMap as KM
import Data.Aeson.Types (parseEither)
import qualified Data.ByteString.Lazy as LBS
import qualified Data.CaseInsensitive as CI
import Data.Text (Text)
import qualified Data.Text as T
import qualified Data.Text.Encoding as TE
import qualified Data.Text.Encoding.Error as TEE
import ExponentialCMS.API (schemaHash)
import ExponentialCMS.Models (ContentBase (..))
import ExponentialCMS.Types
import qualified Network.HTTP.Client as HTTP
import qualified Network.HTTP.Client.TLS as TLS
import qualified Network.HTTP.Types.Status as Status

-- | The version of this client.
clientVersion :: Text
clientVersion = "0.0.1"

-- | The User-Agent a new client sends.
defaultUserAgent :: Text
defaultUserAgent = "exponentialcms-client-haskell/" <> clientVersion

-- | A client of the API at the base URL (@https:\/\/www.example.com\/api\/content\/v1@), sending with
-- http-client and TLS (a new connection manager; share one with 'mkClient' and 'httpTransport').
newClient :: Text -> IO Client
newClient baseUrl = do
  manager <- HTTP.newManager TLS.tlsManagerSettings
  pure (mkClient (httpTransport manager) baseUrl)

-- | A client of the API at the base URL, sending through the given 'Transport': no language, no image
-- aliases, no token, the 'defaultUserAgent'.
mkClient :: Transport -> Text -> Client
mkClient transport baseUrl =
  Client
    { clientBaseUrl = baseUrl
    , clientLanguage = Nothing
    , clientImageAliases = Nothing
    , clientToken = Nothing
    , clientUserAgent = defaultUserAgent
    , clientTransport = transport
    }

-- | Sends with an http-client 'HTTP.Manager' (with 'TLS.tlsManagerSettings' for HTTPS), with a timeout of
-- 30 seconds.
httpTransport :: HTTP.Manager -> Transport
httpTransport manager raw = do
  initial <- HTTP.parseRequest (T.unpack (rawUrl raw))
  let request =
        initial
          { HTTP.method = TE.encodeUtf8 (rawMethod raw)
          , HTTP.requestHeaders = [(CI.mk (TE.encodeUtf8 k), TE.encodeUtf8 v) | (k, v) <- rawRequestHeaders raw]
          , HTTP.responseTimeout = HTTP.responseTimeoutMicro 30000000
          }
  response <- HTTP.httpLbs request manager
  pure
    RawResponse
      { rawStatus = Status.statusCode (HTTP.responseStatus response)
      , rawResponseHeaders = [(text (CI.foldedCase k), text v) | (k, v) <- HTTP.responseHeaders response]
      , rawBody = HTTP.responseBody response :: LBS.ByteString
      }
  where
    text = TE.decodeUtf8With TEE.lenientDecode

-- | A field of a content, by its attribute identifier, as a type of the contract:
-- @field "image" content :: Either String (Maybe Image)@. @Right Nothing@ when the content has no such field
-- or it is empty; @Left@ when it is not that type.
field :: FromJSON a => Text -> ContentBase -> Either String (Maybe a)
field name content = case KM.lookup (Key.fromText name) (contentBaseFields content) of
  Nothing -> Right Nothing
  Just Null -> Right Nothing
  Just value -> fmap Just (parseEither parseJSON value)

-- | Whether the answer comes from an installation with the schema this client was generated from
-- ('schemaHash'); when not, the client should be generated again from its contract.
schemaMatches :: Meta -> Bool
schemaMatches meta = metaSchema meta == Just schemaHash
