{-# LANGUAGE OverloadedStrings #-}

-- | Lists the content below a location, page by page:
--
-- > cabal run -f examples exponentialcms-children -- https://www.example.com/api/content/v1 2 eng-GB
--
-- EXPONENTIAL_API_KEY, when set, is the bearer token.
module Main (main) where

import Control.Exception (throwIO)
import qualified Data.Text as T
import qualified Data.Text.IO as TIO
import qualified ExponentialCMS as Exp
import System.Environment (getArgs, lookupEnv)
import System.Exit (die)

main :: IO ()
main = do
  args <- getArgs
  (baseUrl, location, language) <- case args of
    [b, l] -> pure (b, l, Nothing)
    [b, l, lang] -> pure (b, l, Just (T.pack lang))
    _ -> die "usage: exponentialcms-children <base URL> <location id> [language]"
  token <- lookupEnv "EXPONENTIAL_API_KEY"
  base <- Exp.newClient (T.pack baseUrl)
  let client = base {Exp.clientLanguage = language, Exp.clientToken = fmap T.pack token}
      loop cursor = do
        let params = Exp.defaultListChildrenParams {Exp.listChildrenLimit = Just 25, Exp.listChildrenCursor = cursor}
        answer <- Exp.listChildren client (read location) params
        page <- either throwIO pure answer
        mapM_ line (Exp.contentPageItems page)
        maybe (pure ()) (loop . Just) (Exp.contentPageNextCursor page)
  loop Nothing
  where
    line item =
      TIO.putStrLn
        (T.intercalate "\t" [T.pack (show (Exp.contentBaseId item)), Exp.contentBaseClassIdentifier item, Exp.contentBaseName item])
