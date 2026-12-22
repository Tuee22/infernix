module Infernix.Web.BaseSpec (main, spec) where

import Prelude

import Data.Array (any, length)
import Effect (Effect)
import Generated.Contracts
  ( ModelDescriptor
  , apiBasePath
  , maxInlineOutputLength
  , modelDescriptorRecord
  , models
  , runtimeMode
  )
import Infernix.Web.TestRunner (runSpec)
import Test.Spec (Spec, describe, it)
import Test.Spec.Assertions (shouldEqual)

main :: Effect Unit
main = runSpec spec

spec :: Spec Unit
spec =
  describe "generated contracts" do
    it "publish the active runtime constants" do
      apiBasePath `shouldEqual` "/api"
      maxInlineOutputLength `shouldEqual` 80
      length models `shouldEqual` expectedModelCount runtimeMode
      any hasModelMetadata models `shouldEqual` true

expectedModelCount :: String -> Int
expectedModelCount mode =
  case mode of
    "apple-silicon" -> 16
    "linux-cpu" -> 12
    "linux-gpu" -> 16
    _ -> 0

hasModelMetadata :: ModelDescriptor -> Boolean
hasModelMetadata model =
  let modelValue = modelDescriptorRecord model
  in modelValue.selectedEngine /= "" && modelValue.runtimeLane /= "" && modelValue.runtimeMode == runtimeMode
