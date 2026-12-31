--!strict
-- Server entry point. All logic lives in modules so that it can be type checked and reviewed.
local GameServer = require("./GameServer")

GameServer.start()
