#@
-- Path of Building
--
-- Module: Update Check
-- Checks for updates
--
local connectionProtocol, proxyURL, noSSL = ...

local xml = require("xml")
local sha1 = require("sha1")
local curl = require("lcurl.safe")
local lzip = require("lzip")

local globalRetryLimit = 10
local function downloadFileText(source, file)
	for i = 1, 5 do
		if i > 1 then
			ConPrintf("Retrying... (%d of 5)", i)
		end
		local text = ""
		local easy = curl.easy()
		local escapedUrl = source..easy:escape(file)
		easy:setopt_url(escapedUrl)
		easy:setopt(curl.OPT_ACCEPT_ENCODING, "")
		if connectionProtocol then
			easy:setopt(curl.OPT_IPRESOLVE, connectionProtocol)
		end
		if proxyURL then
			easy:setopt(curl.OPT_PROXY, proxyURL)
		end
		if noSSL then
			easy:setopt(curl.OPT_SSL_VERIFYPEER, 0)
			easy:setopt(curl.OPT_SSL_VERIFYHOST, 0)
			ConPrintf("SSL verification disabled")
		end
		easy:setopt_writefunction(function(data)
			text = text..data
			return true
		end)
		local _, error = easy:perform()
		easy:close()
		if not error then
			return text
		end
		ConPrintf("Download failed (%s)", error:msg())
		if globalRetryLimit == 0 or i == 5 then
			return nil, error:msg()
		end
		globalRetryLimit = globalRetryLimit - 1
	end
end

local function downloadFile(source, file, outName)
	for i = 1, 5 do
		if i > 1 then
			ConPrintf("Retrying... (%d of 5)", i)
		end
		local easy = curl.easy()
		local escapedUrl = source..easy:escape(file)
		easy:setopt_url(escapedUrl)
		easy:setopt(curl.OPT_ACCEPT_ENCODING, "")
		if connectionProtocol then
			easy:setopt(curl.OPT_IPRESOLVE, connectionProtocol)
		end
		if proxyURL then
			easy:setopt(curl.OPT_PROXY, proxyURL)
		end
		if noSSL then
			easy:setopt(curl.OPT_SSL_VERIFYPEER, 0)
			easy:setopt(curl.OPT_SSL_VERIFYHOST, 0)
			ConPrintf("SSL verification disabled")
		end
		local file = io.open(outName, "w+b")
		easy:setopt_writefunction(file)
		local _, error = easy:perform()
		easy:close()
		file:close()
		if not error then
			return true
		end
		ConPrintf("Download failed (%s)", error:msg())
		if globalRetryLimit == 0 or i == 5 then
			return nil, error:msg()
		end
		globalRetryLimit = globalRetryLimit - 1
	end
	return true
end

local function endswith(str, suffix)
	return str:sub(-#suffix) == suffix
end

ConPrintf("Checking for update...")

-- Use built-in helpers to obtain absolute paths without spawning a shell.
local scriptPath, scriptFallback = GetScriptPath()
scriptPath = scriptPath or scriptFallback or "."


local rustyRepo = "https://raw.githubusercontent.com/meehl/rusty-pob-manifest/main/"

-- Load and process local manifest
local localVer
local localPlatform, localBranch
local localFiles = { }
local localManXML = xml.LoadXMLFile(scriptPath.."/manifest.xml")
local localSource
if localManXML and localManXML[1].elem == "PoBVersion" then
	for _, node in ipairs(localManXML[1]) do
		if type(node) == "table" then
			if node.elem == "Version" then
				localVer = node.attrib.number
				localPlatform = node.attrib.platform
				localBranch = node.attrib.branch
			elseif node.elem == "Source" then
				if node.attrib.part == "default" then
					localSource = node.attrib.url
				end
			elseif node.elem == "File" then
				-- skip win32-specific executables and libraries, font files, and UpdateCheck.lua
				if not (node.attrib.runtime == "win32" or endswith(node.attrib.name, ".tga") or endswith(node.attrib.name, ".tgf")) then
					local fullPath
					node.attrib.name = node.attrib.name:gsub("{space}", " ")
					fullPath = scriptPath .. "/" .. node.attrib.name
					localFiles[node.attrib.name] = { sha1 = node.attrib.sha1, part = node.attrib.part, platform = node.attrib.platform, fullPath = fullPath }
				end
			end
		end
	end
end
if not localVer or not localSource or not localBranch or not next(localFiles) then
	ConPrintf("Update check failed: invalid local manifest")
	return nil, "Invalid local manifest"
end
localSource = localSource:gsub("{branch}", localBranch)

local gameVersion
if localSource:find("-PoE2") then
	gameVersion = 2
else
	gameVersion = 1
end

-- Remove leftover Abyss Timeless Jewel data files.
-- Older copies of this script contained a bug that caused files removed from the
-- manifest to not be deleted. This caused crashes for builds using these jewels.
-- TODO: remove once installations have migrated to newer version.
if gameVersion == 1 then
	local legacyJewelFiles = { "AbyssAmanamu", "AbyssKurgal", "AbyssTecrod", "AbyssUlaman", "AbyssZorath" }
	for _, name in ipairs(legacyJewelFiles) do
		local base = scriptPath.."/Data/TimelessJewelData/"..name
		local replacement = io.open(base..".zip.part0", "rb")
		if replacement then
			replacement:close()
			if os.remove(base..".zip") then
				ConPrintf("Removed outdated timeless jewel data file '%s.zip'", name)
			end
		end
	end
end

-- Download and process remote manifest
local remoteVer
local remoteFiles = { }
local remoteSources = { }
local remoteManText, errMsg = downloadFileText(localSource, "manifest.xml")
if not remoteManText then
	ConPrintf("Update check failed: couldn't download version manifest")
	return nil, "Couldn't download version manifest.\nReason: "..errMsg.."\nCheck your internet connectivity.\nIf you are using a proxy, specify it in Options."
end
local remoteManXML = xml.ParseXML(remoteManText)
if remoteManXML and remoteManXML[1].elem == "PoBVersion" then
	for _, node in ipairs(remoteManXML[1]) do
		if type(node) == "table" then
			if node.elem == "Version" then
				remoteVer = node.attrib.number
			elseif node.elem == "Source" then
				if not remoteSources[node.attrib.part] then
					remoteSources[node.attrib.part] = { }
				end
				remoteSources[node.attrib.part]["any"] = node.attrib.url
			elseif node.elem == "File" then
				-- skip win32-specific executables and libraries, font files, and UpdateCheck.lua
				if not (node.attrib.runtime == "win32" or endswith(node.attrib.name, ".tga") or endswith(node.attrib.name, ".tgf")) then
					local fullPath = scriptPath .. "/" .. node.attrib.name
					-- special handling for custom UpdateCheck
					if node.attrib.name == "UpdateCheck.lua" then
						node.attrib.part = "rusty"
						local hash = downloadFileText(rustyRepo, "UpdateCheck.lua.sha1")
						if hash == nil then
							node.attrib.sha1 = "SKIP"
						else
							-- extract only the checksum part and ignore filename
							node.attrib.sha1 = hash:match("^([%x]+)%s")
						end
					end
					remoteFiles[node.attrib.name] = { sha1 = node.attrib.sha1, part = node.attrib.part, platform = node.attrib.platform, fullPath = fullPath }
				end
			end
		end
	end
end

-- Add rusty repo as addditional source for the custom UpdateCheck
remoteSources["rusty"] = { }
remoteSources["rusty"]["any"] = rustyRepo

if not remoteVer or not next(remoteSources) or not next(remoteFiles) then
	ConPrintf("Update check failed: invalid remote manifest")
	return nil, "Invalid remote manifest"
end

-- checks if version1 >= version2
local function isVersionCompatible(version1, version2)
    local function parseVersion(version_str)
        local major, minor, patch = version_str:match("^(%d+)%.(%d+)%.(%d+)")
				if not major then
            return nil, "Invalid version format: " .. version_str
        end
        return tonumber(major), tonumber(minor), tonumber(patch)
    end

    local major1, minor1, patch1 = parseVersion(version1)
		if not major1 then
        return nil, minor1
    end

    local major2, minor2, patch2 = parseVersion(version2)
		if not major2 then
        return nil, minor2
    end

    -- Check if version1 >= version2 for all components
    if major1 > major2 then
        return true
    elseif major1 == major2 then
        if minor1 > minor2 then
            return true
        elseif minor1 == minor2 then
            if patch1 >= patch2 then
                return true
            end
        end
    end

    return false
end

-- Check if remote PoB version is compatible with Rusty Path of Building for non-beta versions
if localBranch ~= "beta" then
	local rustyPobVersionFile = io.open(scriptPath.."/rpob.version", "r")
	if rustyPobVersionFile then
		local rustyPobVersion = rustyPobVersionFile:read("a")

		local compatFile = "Compatibility_pob" .. gameVersion .. ".lua"
		local compatText, errMsg = downloadFileText(rustyRepo, compatFile)
		if not compatText then
			ConPrintf("Update check failed: couldn't download version compatibility info")
			return nil, "Couldn't download version compatibility info.\nReason: "..errMsg.."\nCheck your internet connectivity.\nIf you are using a proxy, specify it in Options."
		else
			local compatTable = loadstring(compatText)()
			local minRequiredRustyPobVersion = compatTable[remoteVer]

			if minRequiredRustyPobVersion == nil then
					ConPrintf("No compatibility info found")
					return "none"
			end

			local compatResult, errMsg = isVersionCompatible(rustyPobVersion, minRequiredRustyPobVersion)
			if compatResult == nil then
					ConPrintf("Update check failed: Invalid version format")
					return nil, errMsg
			else
					if not compatResult then
							ConPrintf("New PoB update available but it is not supported by your current version of Rusty PoB")
							return nil, "New update available but it is not supported\nby your current version of Rusty PoB.\nMinimum required version: "..minRequiredRustyPobVersion

					end
			end
		end
	else
		ConPrintf("Update check failed: RPoB Version file missing")
		return nil, "Rusty Path of Building version file is missing."
	end
end

-- Build lists of files to be updated or deleted
local updateFiles = { }
for name, data in pairs(remoteFiles) do
	data.name = name
	local sanitizedName = name:gsub("{space}", " ")
	if (not localFiles[name] or localFiles[name].sha1 ~= data.sha1) and (not localFiles[sanitizedName] or localFiles[sanitizedName].sha1 ~= data.sha1) then
		table.insert(updateFiles, data)
	elseif localFiles[name] then
		local file = io.open(localFiles[name].fullPath, "rb")
		if not file then
			ConPrintf("Warning: '%s' doesn't exist, it will be re-downloaded", data.name)
			table.insert(updateFiles, data)
		else
			local content = file:read("*a")
			file:close()
			if data.sha1 ~= sha1(content) and data.sha1 ~= sha1(content:gsub("\n", "\r\n")) and data.sha1 ~= "SKIP" then
				ConPrintf("Warning: Integrity check on '%s' failed, it will be replaced", data.name)
				table.insert(updateFiles, data)
			end
		end
	end
end
local deleteFiles = { }
for name, data in pairs(localFiles) do
	data.name = name
	local unSanitizedName = name:gsub(" ", "{space}")
	if not remoteFiles[name] and not remoteFiles[unSanitizedName] and unSanitizedName ~= "UpdateCheck.lua" then
		table.insert(deleteFiles, data)
	end
end

if #updateFiles == 0 and #deleteFiles == 0 then
	ConPrintf("No update available.")
	return "none"
end

MakeDir("Update")
ConPrintf("Downloading update...")

-- Download changelog
downloadFile(localSource, "changelog.txt", scriptPath.."/changelog.txt")

-- Download files that need updating
local failedFile = false
local zipFiles = { }
for index, data in ipairs(updateFiles) do
	if UpdateProgress then
		UpdateProgress("Downloading %d/%d", index, #updateFiles)
	end
	local partSources = remoteSources[data.part]
	local source = partSources[localPlatform] or partSources["any"]
	source = source:gsub("{branch}", localBranch)
	local fileName = scriptPath.."/Update/"..data.name:gsub("[\\/]","{slash}")
	data.updateFileName = fileName
	local zipName = source:match("/([^/]+%.zip)$")
	if zipName then
		if not zipFiles[zipName] then
			ConPrintf("Downloading %s...", zipName)
			local zipFileName = scriptPath.."/Update/"..zipName
			downloadFile(source, "", zipFileName)
			zipFiles[zipName] = lzip.open(zipFileName)
		end
		local zip = zipFiles[zipName]
		if zip then
			local zippedFile = zip:OpenFile(data.name)
			if zippedFile then
				local file = io.open(fileName, "w+b")
				file:write(zippedFile:Read("*a"))
				file:close()
				zippedFile:Close()
			else
				ConPrintf("Couldn't extract '%s' from '%s' (extract failed)", data.name, zipName)
			end
		else
			ConPrintf("Couldn't extract '%s' from '%s' (zip open failed)", data.name, zipName)
		end
	else
		local skipDownload
		local file = io.open(fileName, "rb")
		if file then
			local content = file:read("*all")
			if data.sha1 == sha1(content) or data.sha1 == sha1(content:gsub("\n", "\r\n")) then
				ConPrintf("Using file from previous update attempt '%s'", fileName)
				skipDownload = true
			end
			file:close()
		end
		if not skipDownload then
			ConPrintf("Downloading %s... (%d of %d)", data.name, index, #updateFiles)
			downloadFile(source, data.name, fileName)
		end
	end
	local file = io.open(fileName, "rb")
	if not file then
		failedFile = true
	else
		local content = file:read("*all")
		if data.sha1 ~= sha1(content) and data.sha1 ~= sha1(content:gsub("\n", "\r\n")) then
			ConPrintf("Hash mismatch on '%s'", fileName)
			failedFile = true
		end
		file:close()
	end
end
for name, zip in pairs(zipFiles) do
	zip:Close()
	os.remove(scriptPath.."/Update/"..name)
end
if failedFile then
	ConPrintf("Update failed: one or more files couldn't be downloaded")
	return nil, "One or more files couldn't be downloaded.\nCheck your internet connectivity,\nor try again later."
end

-- Create new manifest
localManXML = { elem = "PoBVersion" }
table.insert(localManXML, { elem = "Version", attrib = { number = remoteVer, platform = localPlatform, branch = localBranch } })
for part, platforms in pairs(remoteSources) do
	for platform, url in pairs(platforms) do
		table.insert(localManXML, { elem = "Source", attrib = { part = part, platform = platform ~= "any" and platform, url = url } })
	end
end
for _, data in pairs(remoteFiles) do
	table.insert(localManXML, { elem = "File", attrib = { name = data.name, sha1 = data.sha1, part = data.part, platform = data.platform } })
end
xml.SaveXMLFile(localManXML, scriptPath.."/Update/manifest.xml")

-- Build list of operations to apply the update
local updateMode = "normal"
local ops = { }
for _, data in pairs(updateFiles) do
	-- Ensure that the destination path of this file exists
	local dirStr = data.fullPath:sub(1,1) == "/" and "/" or ""
	for dir in data.fullPath:gmatch("([^/]+/)") do
		dirStr = dirStr .. dir
		MakeDir(dirStr)
	end
	table.insert(ops, 'move "'..data.updateFileName..'" "'..data.fullPath..'"')

end
for _, data in pairs(deleteFiles) do
	table.insert(ops, 'delete "'..data.fullPath..'"')
end
table.insert(ops, 'move "'..scriptPath..'/Update/manifest.xml" "'..scriptPath..'/manifest.xml"')

-- Write operations file
local opFile = io.open(scriptPath.."/Update/opFile.txt", "w+")
opFile:write(table.concat(ops, "\n"))
opFile:close()

ConPrintf("Update is ready.")
return updateMode
