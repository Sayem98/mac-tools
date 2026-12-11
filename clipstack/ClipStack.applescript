-- ClipStack: a small Maccy-style clipboard manager, written in AppleScript.
-- Lives in the menu bar. Keeps your recent text copies, lets you search them,
-- and lets you save snippets (commands, replies, addresses...) into folders.
-- Everything it stores is encrypted (AES-256) with a key kept in your login Keychain.
-- Install with install.sh (it builds ClipStack.app from this file).

use AppleScript version "2.4"
use framework "Foundation"
use framework "AppKit"
use scripting additions

global maxItems, titleLength, visibleItems
global statusItem, clipHistory, historyFile, snippets, snippetsFile, lastChange, isPaused, autoPaste, encKey
global pendingAction, pendingClip, needsRebuild

-- Defaults; change them any time from the menu: Settings...
on loadSettings()
	set maxItems to my prefInt("maxItems", 50) -- how many recent clips to keep
	set visibleItems to my prefInt("visibleItems", 15) -- how many show in the main menu; the rest go under "More"
	set titleLength to my prefInt("titleLength", 60) -- characters of each clip shown
end loadSettings

on prefInt(theKey, fallback)
	set v to (current application's NSUserDefaults's standardUserDefaults()'s integerForKey:theKey) as integer
	if v < 1 then return fallback
	return v
end prefInt

on run
	my loadSettings()

	set dirPath to (POSIX path of (path to application support folder from user domain)) & "ClipStack"
	current application's NSFileManager's defaultManager()'s createDirectoryAtPath:dirPath withIntermediateDirectories:true attributes:(missing value) |error|:(missing value)
	do shell script "chmod 700 " & quoted form of dirPath -- only your account can open the folder
	set historyFile to dirPath & "/history.enc"
	set snippetsFile to dirPath & "/snippets.enc"
	set problems to ""

	-- The encryption key lives in your login Keychain, not next to the files
	set encKey to my getKey()
	if encKey is missing value then
		if my fileExists(historyFile) or my fileExists(snippetsFile) then
			my setAside({historyFile, snippetsFile})
			set problems to "The encryption key was missing from your Keychain, so the old encrypted files couldn't be opened. They were kept with '.unreadable' added to their names, and ClipStack started fresh."
		end if
		set encKey to my makeKey()
	end if

	-- Recent clips
	set {loadStatus, obj} to my loadEncrypted(historyFile)
	if loadStatus is "ok" then
		set clipHistory to obj
	else
		if loadStatus is "failed" then
			my setAside({historyFile})
			set problems to "Your recent clips couldn't be decrypted, so they were set aside and ClipStack started fresh."
		end if
		set clipHistory to current application's NSMutableArray's new()
	end if

	-- Saved snippets: { folder name : [ {title, text}, ... ] }
	set {loadStatus, obj} to my loadEncrypted(snippetsFile)
	if loadStatus is "ok" then
		set snippets to obj
	else
		if loadStatus is "failed" then
			my setAside({snippetsFile})
			set problems to "Your saved snippets couldn't be decrypted. The file was kept with '.unreadable' added to its name, and nothing was deleted."
		end if
		set snippets to current application's NSMutableDictionary's new()
	end if

	-- One-time move from the older, unencrypted files
	set oldHistory to dirPath & "/history.plist"
	set oldSnippets to dirPath & "/snippets.plist"
	if my fileExists(oldHistory) then
		set oldArr to current application's NSArray's arrayWithContentsOfFile:oldHistory
		if oldArr is not missing value then clipHistory's addObjectsFromArray:oldArr
		if my saveHistory() then do shell script "rm -f " & quoted form of oldHistory
	end if
	if my fileExists(oldSnippets) then
		set oldDict to current application's NSDictionary's dictionaryWithContentsOfFile:oldSnippets
		if oldDict is not missing value then
			repeat with k in ((oldDict's allKeys()) as list)
				set folderName to contents of k
				(snippets's setObject:((oldDict's objectForKey:folderName)'s mutableCopy()) forKey:folderName)
			end repeat
		end if
		if my saveSnippets() then do shell script "rm -f " & quoted form of oldSnippets
	end if
	if problems is not "" then display notification problems with title "ClipStack"

	set userPrefs to current application's NSUserDefaults's standardUserDefaults()
	set isPaused to (userPrefs's boolForKey:"paused") as boolean
	set autoPaste to (userPrefs's boolForKey:"autoPaste") as boolean

	set lastChange to (current application's NSPasteboard's generalPasteboard()'s changeCount()) as integer
	set pendingAction to ""
	set pendingClip to missing value
	set needsRebuild to false
	do shell script ": > ~/Library/Logs/ClipStack.log" -- start a fresh log each launch
	my logLine("ClipStack started")

	set statusItem to current application's NSStatusBar's systemStatusBar()'s statusItemWithLength:(current application's NSVariableStatusItemLength)
	set img to current application's NSImage's imageWithSystemSymbolName:"doc.on.clipboard" accessibilityDescription:"ClipStack"
	img's setTemplate:true
	statusItem's button()'s setImage:img
	my buildMenu()
end run

-- Checks the clipboard twice a second
on idle
	-- Something changed while the menu was open: refresh it now that it's closed
	if needsRebuild then
		set needsRebuild to false
		my buildMenu()
	end if
	-- A row button was clicked: do its job now that the menu has closed
	if pendingAction is not "" then
		set act to pendingAction
		set theClip to pendingClip
		my runRowAction(act, theClip)
		set pendingAction to ""
		set pendingClip to missing value
	end if
	try
		set pb to current application's NSPasteboard's generalPasteboard()
		set c to (pb's changeCount()) as integer
		if c is not lastChange then
			set lastChange to c
			if not isPaused then my captureFrom(pb)
		end if
	end try
	return 0.5
end idle

-- Opening ClipStack again (e.g. from a keyboard shortcut) pops the menu open
on reopen
	try
		statusItem's button()'s performClick:(missing value)
	end try
end reopen

on quit
	continue quit
end quit

-- ================= Recent clips =================

on captureFrom(pb)
	set theTypes to pb's types()
	if theTypes is missing value then return
	-- Skip passwords: password managers mark what they copy as concealed or transient
	if (theTypes's containsObject:"org.nspasteboard.ConcealedType") as boolean then return
	if (theTypes's containsObject:"org.nspasteboard.TransientType") as boolean then return
	set s to pb's stringForType:(current application's NSPasteboardTypeString)
	if s is missing value then return -- not text (an image, a file...)
	set trimmed to s's stringByTrimmingCharactersInSet:(current application's NSCharacterSet's whitespaceAndNewlineCharacterSet())
	if ((trimmed's |length|()) as integer) = 0 then return
	clipHistory's removeObject:s
	clipHistory's insertObject:s atIndex:0
	repeat while ((clipHistory's |count|()) as integer) > maxItems
		clipHistory's removeLastObject()
	end repeat
	my saveHistory()
	my buildMenu()
end captureFrom

on pickClip:sender
	set s to sender's representedObject()
	if s is missing value then set s to my clipAt((sender's tag()) as integer)
	if s is not missing value then my copyClip(s)
end pickClip:

-- Works on the clip itself, not its row number, so the list moving can't make it copy the wrong one
on copyClip(s)
	clipHistory's removeObject:s
	clipHistory's insertObject:s atIndex:0
	my saveHistory()
	my buildMenu()
	my useText(s, missing value)
end copyClip

-- ================= Recent clip rows (text + icon buttons) =================

on rowView(s, i)
	set rowW to 420
	set rowH to 24
	set iconW to 26
	set v to (current application's NSView's alloc()'s initWithFrame:{{0, 0}, {rowW, rowH}})
	
	-- the clip's text: click it to copy
	set tb to (current application's NSButton's buttonWithTitle:(my shortTitle(s)) target:me action:"rowCopy:")
	tb's setBordered:false
	tb's setAlignment:0 -- left
	tb's setFont:(current application's NSFont's menuFontOfSize:0)
	(tb's cell()'s setLineBreakMode:4) -- cut long text with "..."
	tb's setFrame:{{14, 2}, {rowW - 14 - (iconW * 3) - 12, 20}}
	tb's setTag:i
	if ((s's |length|()) as integer) > titleLength then
		tb's setToolTip:s
	else
		tb's setToolTip:"Click to copy"
	end if
	v's addSubview:tb
	
	my addIcon(v, "doc.on.doc", "Copy", "rowCopy:", i, rowW - 12 - iconW * 3)
	my addIcon(v, "folder.badge.plus", "Save to a folder", "rowSave:", i, rowW - 12 - iconW * 2)
	my addIcon(v, "trash", "Delete from Recent", "rowDelete:", i, rowW - 12 - iconW)
	return v
end rowView

on addIcon(v, symbolName, tip, theSel, i, x)
	set img to (current application's NSImage's imageWithSystemSymbolName:symbolName accessibilityDescription:tip)
	set b to (current application's NSButton's buttonWithTitle:"" image:img target:me action:theSel)
	b's setImagePosition:1 -- image only
	b's setBordered:false
	b's setFrame:{{x, 2}, {24, 20}}
	b's setTag:i
	b's setToolTip:tip
	v's addSubview:b
end addIcon

-- Buttons inside the menu don't close it. Each one notes what to do, closes the menu,
-- and the idle handler (which runs twice a second) does the job right after.
on rowCopy:sender
	my queueRow("copy", sender)
end rowCopy:

on rowSave:sender
	my queueRow("save", sender)
end rowSave:

-- Delete happens right away and the menu stays open: the row just disappears
on rowDelete:sender
	set theClip to my clipFor(sender)
	if theClip is missing value then return
	clipHistory's removeObject:theClip
	my saveHistory()
	try
		set rowItem to sender's enclosingMenuItem()
		(rowItem's |menu|()'s removeItem:rowItem)
	end try
	set needsRebuild to true
	my logLine("done: delete (menu stays open)")
end rowDelete:

-- The clip a row button belongs to (stored on its menu row)
on clipFor(sender)
	try
		set rowItem to sender's enclosingMenuItem()
		if rowItem is not missing value then
			set r to rowItem's representedObject()
			if r is not missing value then return r
		end if
	end try
	return my clipAt((sender's tag()) as integer)
end clipFor

on queueRow(act, sender)
	-- Ignore extra clicks while one is still waiting to be handled
	if pendingAction is not "" then
		my logLine("ignored extra click: " & act)
		return
	end if
	set theClip to my clipFor(sender)
	if theClip is missing value then return
	set pendingClip to theClip
	set pendingAction to act
	my logLine("button: " & act & " on row " & (((sender's tag()) as integer) + 1))
	try
		statusItem's menu()'s cancelTracking()
	end try
end queueRow

on runRowAction(act, theClip)
	try
		if act is "copy" then
			my copyClip(theClip)
		else if act is "save" then
			my saveClip(theClip)
		else if act is "delete" then
			my deleteClip(theClip)
		end if
		my logLine("done: " & act)
	on error errMsg number errNum
		my logLine("FAILED: " & act & " -> " & errMsg & " (" & errNum & ")")
	end try
end runRowAction

-- Pick a folder (or make a new one), then a name
on saveClip(s)
	set prevApp to my bringForward()
	set folderName to my askFolder()
	if folderName is missing value then return my giveBack(prevApp)
	set theTitle to my askText("Save to \"" & folderName & "\" with this name:", my shortTitle(s))
	if theTitle is not missing value then my addSnippet(folderName, theTitle, s)
	my giveBack(prevApp)
end saveClip

on deleteClip(s)
	clipHistory's removeObject:s
	my saveHistory()
	my buildMenu()
end deleteClip

on clipAt(i)
	if i >= ((clipHistory's |count|()) as integer) then return missing value
	return (clipHistory's objectAtIndex:i)
end clipAt

-- ================= Settings =================

on openSettings:sender
	set prevApp to my bringForward()
	set theAlert to current application's NSAlert's new()
	theAlert's setMessageText:"ClipStack Settings"
	theAlert's setInformativeText:"Clips that don't fit in the main menu go under \"More\"."
	theAlert's addButtonWithTitle:"Save"
	theAlert's addButtonWithTitle:"Cancel"
	
	-- one page: a label and a box for each setting
	set v to (current application's NSView's alloc()'s initWithFrame:{{0, 0}, {330, 100}})
	set keepField to my settingsRow(v, "Clips to keep (1-1000):", maxItems, 70)
	set showField to my settingsRow(v, "Shown in main menu (1-50):", visibleItems, 36)
	set charsField to my settingsRow(v, "Characters per clip (20-200):", titleLength, 2)
	theAlert's setAccessoryView:v
	theAlert's |window|()'s setInitialFirstResponder:keepField
	
	set buttonPressed to (theAlert's runModal()) as integer
	if buttonPressed is not 1000 then return my giveBack(prevApp) -- 1000 = the first button, Save
	
	set skipped to {}
	set n to my parseNum(keepField's stringValue(), 1, 1000)
	if n is missing value then
		set end of skipped to "clips to keep"
	else
		set maxItems to n
	end if
	set n to my parseNum(showField's stringValue(), 1, 50)
	if n is missing value then
		set end of skipped to "shown in main menu"
	else
		set visibleItems to n
	end if
	set n to my parseNum(charsField's stringValue(), 20, 200)
	if n is missing value then
		set end of skipped to "characters per clip"
	else
		set titleLength to n
	end if
	
	set prefs to current application's NSUserDefaults's standardUserDefaults()
	prefs's setInteger:maxItems forKey:"maxItems"
	prefs's setInteger:visibleItems forKey:"visibleItems"
	prefs's setInteger:titleLength forKey:"titleLength"
	-- apply a smaller limit right away
	repeat while ((clipHistory's |count|()) as integer) > maxItems
		clipHistory's removeLastObject()
	end repeat
	my saveHistory()
	my buildMenu()
	if skipped is not {} then
		set oldTID to AppleScript's text item delimiters
		set AppleScript's text item delimiters to ", "
		set skippedText to skipped as text
		set AppleScript's text item delimiters to oldTID
		display dialog "These weren't whole numbers in the allowed range, so they were left as before: " & skippedText & "." with title "ClipStack Settings" buttons {"OK"} default button 1
	end if
	my giveBack(prevApp)
end openSettings:

-- Adds "label  [box]" at height y; returns the box
on settingsRow(v, labelText, currentValue, y)
	set lbl to (current application's NSTextField's labelWithString:labelText)
	lbl's setFrame:{{0, y + 3}, {220, 20}}
	v's addSubview:lbl
	set fld to (current application's NSTextField's textFieldWithString:(currentValue as text))
	fld's setFrame:{{230, y}, {90, 24}}
	v's addSubview:fld
	return fld
end settingsRow

-- Whole number between lo and hi, or missing value
on parseNum(str, lo, hi)
	try
		set n to (str as text) as integer
		if n >= lo and n <= hi then return n
	end try
	return missing value
end parseNum

on clearHistory:sender
	clipHistory's removeAllObjects()
	my saveHistory()
	my buildMenu()
end clearHistory:

-- ================= Saved snippets (folders) =================

on pickSnippet:sender
	my useText(sender's representedObject(), missing value)
end pickSnippet:

-- "Save a Clip to a Folder...": pick a recent clip, a folder and a name
on saveToFolder:sender
	set prevApp to my bringForward()
	set n to (clipHistory's |count|()) as integer
	if n = 0 then
		display dialog "Copy something first, then save it from here." with title "ClipStack" buttons {"OK"} default button 1
		my giveBack(prevApp)
		return
	end if
	set choices to {}
	repeat with i from 0 to n - 1
		set end of choices to ((i + 1) as text) & ".  " & my shortTitle((clipHistory's objectAtIndex:i))
	end repeat
	set picked to choose from list choices with title "ClipStack" with prompt "Which clip do you want to save? (The top one is what's on your clipboard now.)" default items {item 1 of choices} OK button name "Next"
	if picked is false then return my giveBack(prevApp)
	set s to (clipHistory's objectAtIndex:((my leadingNumber(item 1 of picked)) - 1))
	set folderName to my askFolder()
	if folderName is missing value then return my giveBack(prevApp)
	set theTitle to my askText("Name for this snippet:", my shortTitle(s))
	if theTitle is missing value then return my giveBack(prevApp)
	my addSnippet(folderName, theTitle, s)
	my giveBack(prevApp)
end saveToFolder:

-- "Add Snippet..." inside a folder: type it in directly
on addSnippetTo:sender
	set folderName to (sender's representedObject()) as text
	set prevApp to my bringForward()
	set body to my askText("Text or command to save in \"" & folderName & "\":", "")
	if body is missing value then return my giveBack(prevApp)
	set theTitle to my askText("Name for this snippet:", my shortTitle(current application's NSString's stringWithString:body))
	if theTitle is missing value then return my giveBack(prevApp)
	my addSnippet(folderName, theTitle, body)
	my giveBack(prevApp)
end addSnippetTo:

on newFolder:sender
	set prevApp to my bringForward()
	set folderName to my askText("Name for the new folder:", "")
	if folderName is not missing value then
		if (snippets's objectForKey:folderName) is missing value then (snippets's setObject:(current application's NSMutableArray's new()) forKey:folderName)
		my saveSnippets()
		my buildMenu()
	end if
	my giveBack(prevApp)
end newFolder:

on deleteSnippets:sender
	set folderName to (sender's representedObject()) as text
	set arr to (snippets's objectForKey:folderName)
	set n to (arr's |count|()) as integer
	if n = 0 then return
	set prevApp to my bringForward()
	set choices to {}
	repeat with i from 0 to n - 1
		set end of choices to ((i + 1) as text) & ".  " & (((arr's objectAtIndex:i)'s objectForKey:"title") as text)
	end repeat
	set picked to choose from list choices with title "ClipStack" with prompt "Pick snippets to delete from \"" & folderName & "\" (Cmd-click for several):" OK button name "Delete" with multiple selections allowed
	if picked is false then return my giveBack(prevApp)
	-- delete from the bottom up so the numbers stay right
	repeat with k from (count of picked) to 1 by -1
		arr's removeObjectAtIndex:((my leadingNumber(item k of picked)) - 1)
	end repeat
	my saveSnippets()
	my buildMenu()
	my giveBack(prevApp)
end deleteSnippets:

on deleteFolder:sender
	set folderName to (sender's representedObject()) as text
	set n to ((snippets's objectForKey:folderName)'s |count|()) as integer
	set prevApp to my bringForward()
	try
		display dialog "Delete the folder \"" & folderName & "\" and its " & n & " snippet(s)? This can't be undone." with title "ClipStack" buttons {"Cancel", "Delete"} default button "Cancel" cancel button "Cancel" with icon caution
	on error
		return my giveBack(prevApp)
	end try
	snippets's removeObjectForKey:folderName
	my saveSnippets()
	my buildMenu()
	my giveBack(prevApp)
end deleteFolder:

on addSnippet(folderName, theTitle, body)
	set arr to (snippets's objectForKey:folderName)
	if arr is missing value then
		set arr to current application's NSMutableArray's new()
		(snippets's setObject:arr forKey:folderName)
	end if
	arr's addObject:(current application's NSDictionary's dictionaryWithObjects:{theTitle, body} forKeys:{"title", "text"})
	my saveSnippets()
	my buildMenu()
end addSnippet

-- Returns a folder name, or missing value if cancelled
on askFolder()
	set newLabel to "+ New Folder..."
	set choices to (my sortedFolders()) & {newLabel}
	set picked to choose from list choices with title "ClipStack" with prompt "Save it in which folder?" default items {item 1 of choices} OK button name "Next"
	if picked is false then return missing value
	set folderName to item 1 of picked
	if folderName is newLabel then return my askText("Name for the new folder:", "")
	return folderName
end askFolder

on sortedFolders()
	return ((snippets's allKeys()'s sortedArrayUsingSelector:"localizedCaseInsensitiveCompare:") as list)
end sortedFolders

-- ================= Search =================

on searchClips:sender
	set prevApp to my bringForward()
	set q to my askText("Search your recent clips and saved snippets (leave empty to see everything):", "")
	if q is missing value then set q to ""
	set qs to current application's NSString's stringWithString:q
	set results to {}
	set texts to {}
	repeat with f in my sortedFolders()
		set folderName to contents of f
		set arr to (snippets's objectForKey:folderName)
		repeat with i from 0 to ((arr's |count|()) as integer) - 1
			set d to (arr's objectAtIndex:i)
			set t to (d's objectForKey:"title")
			set body to (d's objectForKey:"text")
			if my matches(t, qs) or my matches(body, qs) then
				set end of texts to body
				set end of results to ((count of texts) as text) & ".  [" & folderName & "]  " & (t as text)
			end if
		end repeat
	end repeat
	repeat with i from 0 to ((clipHistory's |count|()) as integer) - 1
		set s to (clipHistory's objectAtIndex:i)
		if my matches(s, qs) then
			set end of texts to s
			set end of results to ((count of texts) as text) & ".  " & my shortTitle(s)
		end if
	end repeat
	if results is {} then
		display dialog "Nothing matches \"" & q & "\"." with title "ClipStack" buttons {"OK"} default button 1
		return my giveBack(prevApp)
	end if
	set picked to choose from list results with title "ClipStack" with prompt "Pick one to copy (saved snippets show their [folder]):" default items {item 1 of results} OK button name "Copy"
	if picked is false then return my giveBack(prevApp)
	my useText(item (my leadingNumber(item 1 of picked)) of texts, prevApp)
end searchClips:

on matches(s, qs)
	if ((qs's |length|()) as integer) = 0 then return true
	return ((current application's NSString's stringWithString:s)'s localizedCaseInsensitiveContainsString:qs) as boolean
end matches

-- ================= Menu =================

on buildMenu()
	set theMenu to current application's NSMenu's alloc()'s initWithTitle:"ClipStack"
	theMenu's setAutoenablesItems:false

	my addAction(theMenu, "Search...", "searchClips:", "f", missing value)
	theMenu's addItem:(current application's NSMenuItem's separatorItem())

	-- Saved folders
	my addLabel(theMenu, "Saved")
	repeat with f in my sortedFolders()
		set folderName to contents of f
		set arr to (snippets's objectForKey:folderName)
		set c to (arr's |count|()) as integer
		set sub to (current application's NSMenu's alloc()'s initWithTitle:folderName)
		sub's setAutoenablesItems:false
		if c = 0 then my addLabel(sub, "Empty")
		repeat with i from 0 to c - 1
			set d to (arr's objectAtIndex:i)
			set mi to my addAction(sub, ((d's objectForKey:"title") as text), "pickSnippet:", "", (d's objectForKey:"text"))
			mi's setToolTip:(d's objectForKey:"text")
		end repeat
		sub's addItem:(current application's NSMenuItem's separatorItem())
		my addAction(sub, "Add Snippet...", "addSnippetTo:", "", folderName)
		my addAction(sub, "Delete Snippets...", "deleteSnippets:", "", folderName)
		my addAction(sub, "Delete Folder...", "deleteFolder:", "", folderName)
		set fi to (theMenu's addItemWithTitle:(folderName & "  (" & c & ")") action:(missing value) keyEquivalent:"")
		theMenu's setSubmenu:sub forItem:fi
	end repeat
	my addAction(theMenu, "Save a Clip to a Folder...", "saveToFolder:", "s", missing value)
	my addAction(theMenu, "New Folder...", "newFolder:", "", missing value)
	theMenu's addItem:(current application's NSMenuItem's separatorItem())

	-- Recent clips: click the text to copy; the icons on the right copy, save to a folder, or delete
	my addLabel(theMenu, "Recent")
	set n to (clipHistory's |count|()) as integer
	if n = 0 then my addLabel(theMenu, "Nothing copied yet")
	-- The newest few go in the main menu; older ones go in a "More" submenu, which scrolls when it's long
	set moreMenu to (current application's NSMenu's alloc()'s initWithTitle:"More")
	moreMenu's setAutoenablesItems:false
	repeat with i from 0 to n - 1
		set s to (clipHistory's objectAtIndex:i)
		set keyEq to ""
		if i < 9 and i < visibleItems then set keyEq to ((i + 1) as text) -- Cmd-1 ... Cmd-9 while the menu is open
		if i < visibleItems then
			set targetMenu to theMenu
		else
			set targetMenu to moreMenu
		end if
		set mi to my addAction(targetMenu, my shortTitle(s), "pickClip:", keyEq, missing value)
		mi's setTag:i
		mi's setRepresentedObject:s
		mi's setView:(my rowView(s, i))
	end repeat
	if n > visibleItems then
		set moreItem to (theMenu's addItemWithTitle:("More (" & (n - visibleItems) & " older)") action:(missing value) keyEquivalent:"")
		theMenu's setSubmenu:moreMenu forItem:moreItem
	end if
	theMenu's addItem:(current application's NSMenuItem's separatorItem())

	set mi to my addAction(theMenu, "Paste automatically", "toggleAutoPaste:", "", missing value)
	if autoPaste then mi's setState:1
	set mi to my addAction(theMenu, "Pause", "togglePause:", "", missing value)
	if isPaused then mi's setState:1
	my addAction(theMenu, "Clear Recent", "clearHistory:", "", missing value)
	my addAction(theMenu, "Settings...", "openSettings:", ",", missing value)
	theMenu's addItem:(current application's NSMenuItem's separatorItem())
	my addAction(theMenu, "Quit ClipStack", "quitApp:", "q", missing value)
	statusItem's setMenu:theMenu
end buildMenu

on addAction(theMenu, theTitle, theSel, theKey, rep)
	set mi to (theMenu's addItemWithTitle:theTitle action:theSel keyEquivalent:theKey)
	mi's setTarget:me
	if rep is not missing value then mi's setRepresentedObject:rep
	return mi
end addAction

on addLabel(theMenu, theTitle)
	set mi to (theMenu's addItemWithTitle:theTitle action:(missing value) keyEquivalent:"")
	mi's setEnabled:false
end addLabel

-- ================= Settings toggles =================

on toggleAutoPaste:sender
	set autoPaste to not autoPaste
	current application's NSUserDefaults's standardUserDefaults()'s setBool:autoPaste forKey:"autoPaste"
	if autoPaste then
		-- Pasting into other apps needs Accessibility permission; this makes macOS ask for it
		try
			tell application "System Events" to get name of first process
		end try
	end if
	my buildMenu()
end toggleAutoPaste:

on togglePause:sender
	set isPaused to not isPaused
	current application's NSUserDefaults's standardUserDefaults()'s setBool:isPaused forKey:"paused"
	set lastChange to (current application's NSPasteboard's generalPasteboard()'s changeCount()) as integer
	my buildMenu()
end togglePause:

on quitApp:sender
	tell me to quit
end quitApp:

-- ================= Helpers =================

-- Puts text on the clipboard, returns focus to the app you were in, and pastes if that's on
on useText(s, prevApp)
	set pb to current application's NSPasteboard's generalPasteboard()
	pb's clearContents()
	pb's setString:s forType:(current application's NSPasteboardTypeString)
	set lastChange to (pb's changeCount()) as integer
	if prevApp is not missing value then
		my giveBack(prevApp)
		delay 0.3
	end if
	if autoPaste then
		delay 0.15
		try
			tell application "System Events" to keystroke "v" using command down
		end try
	end if
end useText

-- Bring ClipStack's dialogs to the front; remembers which app you were in
on bringForward()
	set prevApp to current application's NSWorkspace's sharedWorkspace()'s frontmostApplication()
	current application's NSApplication's sharedApplication()'s activateIgnoringOtherApps:true
	return prevApp
end bringForward

on giveBack(prevApp)
	try
		if prevApp is not missing value then prevApp's activateWithOptions:0
	end try
	return true
end giveBack

-- Returns the typed text (trimmed), or missing value if cancelled or empty
on askText(thePrompt, defaultText)
	try
		set t to text returned of (display dialog thePrompt default answer defaultText with title "ClipStack" buttons {"Cancel", "OK"} default button "OK" cancel button "Cancel")
	on error
		return missing value
	end try
	set t to ((current application's NSString's stringWithString:t)'s stringByTrimmingCharactersInSet:(current application's NSCharacterSet's whitespaceAndNewlineCharacterSet())) as text
	if t is "" then return missing value
	return t
end askText

-- One line, extra spaces removed, cut to titleLength characters
on shortTitle(s)
	set s to current application's NSString's stringWithString:s
	set ws to current application's NSCharacterSet's whitespaceAndNewlineCharacterSet()
	set parts to (s's componentsSeparatedByCharactersInSet:ws)
	set parts to (parts's filteredArrayUsingPredicate:(current application's NSPredicate's predicateWithFormat:"length > 0"))
	set t to (parts's componentsJoinedByString:" ")
	if ((t's |length|()) as integer) > titleLength then
		set r to (t's rangeOfComposedCharacterSequencesForRange:{location:0, |length|:titleLength})
		return ((t's substringWithRange:r) as text) & "..."
	end if
	return t as text
end shortTitle

-- "12.  some text" -> 12
on leadingNumber(s)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to "."
	set n to (text item 1 of s) as integer
	set AppleScript's text item delimiters to oldTID
	return n
end leadingNumber

-- ================= Encryption =================
-- Files are encrypted with AES-256 by macOS's built-in openssl. The data is passed
-- through a pipe, so the unencrypted text is never written to disk.

on getKey()
	try
		return do shell script "security find-generic-password -a ClipStack -s ClipStack -w"
	on error
		return missing value
	end try
end getKey

on makeKey()
	set k to do shell script "openssl rand -hex 32"
	do shell script "security add-generic-password -U -a ClipStack -s ClipStack -l 'ClipStack encryption key' -w " & k
	return k
end makeKey

-- Returns {"ok", object} / {"none", missing value} / {"failed", missing value}
on loadEncrypted(thePath)
	if not my fileExists(thePath) then return {"none", missing value}
	set plainData to my runOpenSSL({"enc", "-d", "-aes-256-cbc", "-md", "sha256", "-pass", "env:CLIPKEY", "-in", thePath}, missing value)
	if plainData is missing value then return {"failed", missing value}
	set {obj, err} to current application's NSPropertyListSerialization's propertyListWithData:plainData options:(current application's NSPropertyListMutableContainersAndLeaves) format:(missing value) |error|:(reference)
	if obj is missing value then return {"failed", missing value}
	return {"ok", obj}
end loadEncrypted

-- Encrypts to a temporary file, then swaps it in, so a failed save never damages the old file
on saveEncrypted(obj, thePath)
	try
		set {theData, err} to current application's NSPropertyListSerialization's dataWithPropertyList:obj format:(current application's NSPropertyListBinaryFormat_v1_0) options:0 |error|:(reference)
		if theData is missing value then error "serialize"
		set tmpPath to thePath & ".tmp"
		if my runOpenSSL({"enc", "-aes-256-cbc", "-md", "sha256", "-salt", "-pass", "env:CLIPKEY", "-out", tmpPath}, theData) is missing value then error "encrypt"
		do shell script "mv -f " & quoted form of tmpPath & " " & quoted form of thePath
		return true
	on error
		display notification "Couldn't save " & thePath with title "ClipStack"
		return false
	end try
end saveEncrypted

-- Runs openssl with the key in its environment; returns its output, or missing value if it failed
on runOpenSSL(args, inputData)
	try
		set task to current application's NSTask's new()
		task's setExecutableURL:(current application's NSURL's fileURLWithPath:"/usr/bin/openssl")
		task's setArguments:args
		task's setEnvironment:(current application's NSDictionary's dictionaryWithObject:encKey forKey:"CLIPKEY")
		set outPipe to current application's NSPipe's pipe()
		task's setStandardOutput:outPipe
		task's setStandardError:(current application's NSFileHandle's fileHandleWithNullDevice())
		if inputData is not missing value then
			set inPipe to current application's NSPipe's pipe()
			task's setStandardInput:inPipe
		end if
		set {ok, err} to task's launchAndReturnError:(reference)
		if not (ok as boolean) then return missing value
		if inputData is not missing value then
			inPipe's fileHandleForWriting()'s writeData:inputData
			inPipe's fileHandleForWriting()'s closeFile()
		end if
		set outData to outPipe's fileHandleForReading()'s readDataToEndOfFile()
		task's waitUntilExit()
		if ((task's terminationStatus()) as integer) is not 0 then return missing value
		return outData
	on error
		return missing value
	end try
end runOpenSSL

-- Writes to ~/Library/Logs/ClipStack.log (actions and errors only, never what you copied)
on logLine(msg)
	try
		do shell script "printf '%s %s\\n' \"$(date +%T)\" " & quoted form of msg & " >> ~/Library/Logs/ClipStack.log"
	end try
end logLine

on fileExists(thePath)
	return (current application's NSFileManager's defaultManager()'s fileExistsAtPath:thePath) as boolean
end fileExists

-- Renames files that can't be opened, instead of deleting them
on setAside(paths)
	repeat with p in paths
		set p to contents of p
		if my fileExists(p) then do shell script "mv -f " & quoted form of p & " " & quoted form of (p & ".unreadable-" & (do shell script "date +%Y%m%d-%H%M%S"))
	end repeat
end setAside

on saveHistory()
	return my saveEncrypted(clipHistory, historyFile)
end saveHistory

on saveSnippets()
	return my saveEncrypted(snippets, snippetsFile)
end saveSnippets
