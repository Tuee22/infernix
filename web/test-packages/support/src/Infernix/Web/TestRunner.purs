module Infernix.Web.TestRunner (runSpec) where

import Prelude

import Data.Identity (Identity(..))
import Data.Newtype (un)
import Effect (Effect)
import Effect.Aff (error, launchAff_, throwError)
import Test.Spec (Spec)
import Test.Spec.Reporter.Console (consoleReporter)
import Test.Spec.Runner (defaultConfig, evalSpecT)
import Test.Spec.Summary (successful)

runSpec :: Spec Unit -> Effect Unit
runSpec spec =
  launchAff_ do
    results <-
      un Identity $
        evalSpecT
          (defaultConfig { exit = false })
          [ consoleReporter ]
          spec

    unless (successful results) do
      throwError (error "PureScript unit tests failed")
