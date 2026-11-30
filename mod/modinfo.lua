name = "Iriska The Cat"
-- a local copy (not the Workshop download) shows up as "(dev)" in the mods list
if folder_name ~= nil and not folder_name:find("^workshop%-") then
    name = name .. " (dev)"
end
description = "Iriska, a chubby fluffy cat who lives near the portal."
author = "Iriska mod"
version = "0.1.0"

api_version = 10
dst_compatible = true
all_clients_require_mod = true
client_only_mod = false

server_filter_tags = {"iriska"}

icon_atlas = "modicon.xml"
icon = "modicon.tex"
