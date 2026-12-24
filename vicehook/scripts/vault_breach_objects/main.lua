-- Vault Breach on ViceHook: makes the duffel bag and the charges when vault_sticky.luau asks for them.
-- A Luau script cannot create objects on ViceHook, a Lua mod can. Nothing else is done here.

vh.on("vaultbreach.make", function(_, v)
  if type(v) ~= "table" or type(v.model) ~= "string" then return end
  local key = math.tointeger(tonumber(v.model))
  local x, y, z = tonumber(v.x), tonumber(v.y), tonumber(v.z)
  if not (key and x and y and z) then return vh.log("request not understood") end
  vh.after(0, function()
    if not vh.spawn_object(key, {x = x, y = y, z = z}, 0.0) then vh.log("the game made no object for " .. v.model) end
  end)
end)
vh.log("ready")
