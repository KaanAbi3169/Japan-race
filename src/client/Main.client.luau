--!strict
-- Client entry point.
if not game:IsLoaded() then
	game.Loaded:Wait()
end
local ClientMain = require("./ClientMain")

ClientMain.start()
