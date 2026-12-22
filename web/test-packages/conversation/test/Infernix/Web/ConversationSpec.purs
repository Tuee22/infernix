module Infernix.Web.ConversationSpec (main) where

import Prelude

import Effect (Effect)
import Infernix.Web.ArtifactsSpec as Artifacts
import Infernix.Web.ChatSpec as Chat
import Infernix.Web.ContractsSpec as Contracts
import Infernix.Web.TestRunner (runSpec)

main :: Effect Unit
main =
  runSpec do
    Contracts.spec
    Chat.spec
    Artifacts.spec
