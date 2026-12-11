-- Mac Usage Guard
-- Runs every minute in the background (started by launchd, see the installer).
-- Warns you when the whole Mac's CPU, memory or GPU reaches 90% (CRITICAL at 95%),
-- or when one process keeps hogging the CPU. It lists the processes using the most
-- and lets you force quit the ones you pick.
--
-- Try it any time, even when nothing is wrong:
--   osascript ~/Library/Application\ Support/MacUsageGuard/MacUsageGuard.scpt test

-- ===== Settings (edit these, then run the installer again) =====
-- Whole-system limits (% of the Mac's total capacity)
property systemCpuLimit : 90 -- all CPU cores together
property memUsedLimit : 90 -- memory used, as Activity Monitor counts it (app + wired + compressed)
property gpuLimit : 90 -- graphics processor
property criticalLevel : 95 -- at or above this, the warning says CRITICAL instead of high
-- One process hogging the CPU
property cpuLimit : 80 -- % CPU for a single process (100 = one full core)
-- CPU and GPU must stay over their limit this many checks in a row (1 check = 1 minute),
-- so short spikes (opening an app, exporting a file) don't set it off. Memory warns at once.
property cpuChecksInARow : 2
property listSize : 8 -- how many processes to show in the list
property cooldownMinutes : 10 -- quiet time after each warning
property snoozeMinutes : 60 -- quiet time after pressing Snooze
-- macOS background jobs that often run hot for a while and then stop by themselves
-- (photo analysis, Spotlight indexing, Time Machine...). They never trigger a warning,
-- but still show in the list if you open Review.
property ignoredNames : {"mediaanalysisd", "photoanalysisd", "mds_stores", "mds", "mdworker_shared", "mdworker", "backupd", "softwareupdated", "corespotlightd", "suggestd"}
-- After the Mac wakes up or starts, stay quiet this long while things settle
property wakeGraceMinutes : 5
-- Never offered for force quit: killing these crashes the Mac or logs you out
property protectedNames : {"kernel_task", "launchd", "WindowServer", "loginwindow", "osascript"}
-- ================================================================

global stateDir

on run argv
	set testMode to false
	try
		if (count of argv) > 0 then
			if (item 1 of argv) is "test" then set testMode to true
		end if
	end try

	set stateDir to (POSIX path of (path to application support folder from user domain)) & "MacUsageGuard/"
	do shell script "mkdir -p " & quoted form of stateDir

	-- ---------- Just woke up? ----------
	-- If more than 3 minutes passed since the last check, the Mac was asleep or off.
	-- Start the strike counts over and stay quiet for a few minutes while it settles.
	set sd to quoted form of stateDir
	set wakeState to do shell script "cd " & sd & "; now=$(date +%s); last=$(cat last_run 2>/dev/null || echo $now); echo $now > last_run; if [ $((now - last)) -gt 180 ]; then echo $((now + " & (wakeGraceMinutes * 60) & ")) > grace_until; rm -f cpu_strikes sys_cpu_strikes gpu_strikes; fi; g=$(cat grace_until 2>/dev/null || echo 0); if [ $now -lt $g ]; then echo grace; else echo ok; fi"
	if wakeState is "grace" and not testMode then return
	
	-- ---------- CPU, measured like Activity Monitor ----------
	-- top watches for one second and reports what each process really used in that second.
	-- (ps gives a long-term average, which is wildly off right after the Mac wakes up.)
	set sysCpu to 0
	set topCpu to {} -- {pid, cpu} pairs, busiest first
	try
		set topOut to paragraphs of (do shell script "LC_ALL=C top -l 2 -n 15 -o cpu -s 1 -stats pid,cpu | awk '/^CPU usage/ {n++; if (n == 2) {v=$(NF-1); sub(/%/, \"\", v); print int(100 - v + 0.5)}} n == 2 && /^PID/ {p=1; next} p && NF == 2 {printf \"%s|%d\\n\", $1, $2 + 0.5}'")
		set sysCpu to (item 1 of topOut) as integer
		repeat with ln in rest of topOut
			set f to my splitText(contents of ln, "|")
			if (count of f) = 2 then set end of topCpu to {(item 1 of f) as integer, (item 2 of f) as integer}
		end repeat
	end try
	
	-- Names, memory and owner for those processes come from ps; CPU comes from top
	set cpuRows to {}
	if topCpu is not {} then
		set pidList to {}
		repeat with t in topCpu
			set end of pidList to (item 1 of t) as text
		end repeat
		set psRows to my topProcesses("-p " & my joinText(pidList, ","))
		repeat with t in topCpu
			repeat with r in psRows
				if (pPid of r) = (item 1 of t) then
					set r2 to contents of r
					set pCpu of r2 to (item 2 of t)
					set end of cpuRows to r2
					exit repeat
				end if
			end repeat
		end repeat
	end if
	
	-- ---------- One process hogging the CPU, for how many checks in a row ----------
	set oldStrikes to my readLines(stateDir & "cpu_strikes")
	set newStrikes to {}
	set stuck to {}
	repeat with r in cpuRows
		if (pCpu of r) >= cpuLimit and (pBase of r) is not in ignoredNames then
			set n to 1
			repeat with s in oldStrikes
				set parts to my splitText(contents of s, " ")
				if (count of parts) = 2 then
					if (item 1 of parts) = ((pPid of r) as text) then set n to ((item 2 of parts) as integer) + 1
				end if
			end repeat
			set end of newStrikes to ((pPid of r) as text) & " " & n
			if n >= cpuChecksInARow then set end of stuck to contents of r
		end if
	end repeat
	my writeLines(stateDir & "cpu_strikes", newStrikes)
	
	-- ---------- Whole system: CPU, memory, GPU ----------
	set sysCpuStrikes to my bumpStrike("sys_cpu_strikes", sysCpu >= systemCpuLimit)
	set cpuHigh to (sysCpuStrikes >= cpuChecksInARow)

	set gpu to 0
	try
		set gpu to (do shell script "ioreg -r -d 1 -w 0 -c IOAccelerator | grep -o '\"Device Utilization %\"=[0-9]*' | awk -F= 'BEGIN {m=0} {if ($2+0 > m) m=$2+0} END {print m}'") as integer
	end try
	set gpuStrikes to my bumpStrike("gpu_strikes", gpu >= gpuLimit)
	set gpuHigh to (gpuStrikes >= cpuChecksInARow)

	set memPct to 0
	set memUsedText to "?"
	try
		set memParts to my splitText(do shell script "LC_ALL=C vm_stat | awk -v total=$(sysctl -n hw.memsize) '/page size of/ {ps=$8} /Anonymous pages/ {an=$3} /Pages purgeable/ {pu=$3} /Pages wired down/ {wi=$4} /occupied by compressor/ {co=$5} END {u=(an-pu+wi+co)*ps; printf \"%d|%.1f of %.0f GB\", u*100/total, u/1073741824, total/1073741824}'", "|")
		set memPct to (item 1 of memParts) as integer
		set memUsedText to item 2 of memParts
	end try
	set memLow to (memPct >= memUsedLimit)

	if not testMode then
		if (count of stuck) = 0 and not memLow and not cpuHigh and not gpuHigh then return
		if my isQuiet() then return
	end if

	-- ---------- Build the warning ----------
	set swapText to "unknown"
	try
		set swapText to do shell script "LC_ALL=C sysctl -n vm.swapusage | awk '{v=$6; sub(/M/, \"\", v); printf \"%.1f GB\", v/1024}'"
	end try

	set reasons to ""
	if cpuHigh then set reasons to reasons & "- " & my level(sysCpu) & " CPU: the whole processor is " & sysCpu & "% busy, for " & cpuChecksInARow & "+ minutes." & return
	if memLow then set reasons to reasons & "- " & my level(memPct) & " MEMORY: " & memPct & "% used (" & memUsedText & ", swap: " & swapText & ")." & return
	if gpuHigh then set reasons to reasons & "- " & my level(gpu) & " GPU: graphics is " & gpu & "% busy, for " & cpuChecksInARow & "+ minutes. (macOS doesn't show per-app GPU use to scripts, so the list shows the busiest apps.)" & return
	repeat with r in stuck
		set reasons to reasons & "- " & (pLabel of r) & " is using " & (pCpu of r) & "% CPU and has stayed that high for " & cpuChecksInARow & "+ minutes." & return
	end repeat
	if testMode and reasons is "" then set reasons to "- Test run: nothing is over the limits right now." & return
	if testMode then set reasons to reasons & return & "Right now: CPU " & sysCpu & "%, memory " & memPct & "% (" & memUsedText & "), GPU " & gpu & "%, swap " & swapText & "." & return

	set listRows to {}
	if (count of stuck) > 0 or cpuHigh or gpuHigh or testMode then set listRows to my firstN(cpuRows, listSize)
	if memLow then
		repeat with r in my firstN(my topProcesses("-A -m"), listSize)
			if not my hasPid(listRows, pPid of r) then set end of listRows to contents of r
		end repeat
	end if

	-- ---------- Step 1: warn ----------
	display notification "Something is slowing your Mac down." with title "Mac Usage Guard" sound name "Funk"
	activate
	try
		set d to display dialog "Your Mac is under heavy load:" & return & return & reasons with title "Mac Usage Guard" buttons {"Snooze " & snoozeMinutes & " min", "Not now", "Review..."} default button 3 with icon caution giving up after 300
	on error
		my setQuiet(cooldownMinutes)
		return
	end try
	if gave up of d then
		my setQuiet(cooldownMinutes)
		return
	end if
	set b to button returned of d
	if b starts with "Snooze" then
		my setQuiet(snoozeMinutes)
		return
	else if b is "Not now" then
		my setQuiet(cooldownMinutes)
		return
	end if

	-- ---------- Step 2: pick what to force quit ----------
	set choices to {}
	repeat with r in listRows
		set end of choices to my describe(contents of r)
	end repeat
	activate
	set picked to choose from list choices with title "Mac Usage Guard" with prompt "Pick what to force quit (Cmd-click to pick several). Unsaved work in them will be lost." OK button name "Force Quit..." cancel button name "Cancel" with multiple selections allowed
	if picked is false then
		my setQuiet(cooldownMinutes)
		return
	end if

	set toKill to {}
	set names to ""
	repeat with p in picked
		set thePid to my pidFromChoice(contents of p)
		repeat with r in listRows
			if (pPid of r) = thePid then
				set end of toKill to contents of r
				set names to names & "- " & (pLabel of r) & return
			end if
		end repeat
	end repeat

	-- ---------- Step 3: confirm, then force quit ----------
	activate
	try
		display dialog "Force quit these? Any unsaved work in them will be lost." & return & return & names with title "Mac Usage Guard" buttons {"Cancel", "Force Quit"} default button "Cancel" cancel button "Cancel" with icon caution
	on error
		my setQuiet(cooldownMinutes)
		return
	end try

	set myName to short user name of (system info)
	set doneNames to ""
	set failedNames to ""
	repeat with r in toKill
		set outcome to my forceQuit(contents of r, myName)
		if outcome is "failed" then
			set failedNames to failedNames & "- " & (pLabel of r) & return
		else
			set doneNames to doneNames & (pLabel of r) & "  "
		end if
	end repeat

	if failedNames is not "" then
		activate
		display dialog "Couldn't force quit:" & return & return & failedNames with title "Mac Usage Guard" buttons {"OK"} default button 1
	end if
	if doneNames is not "" then display notification doneNames with title "Force quit"
	my setQuiet(cooldownMinutes)
end run

-- Processes sorted by CPU ("-r") or by memory ("-m").
-- Each row: {pPid, pCpu, pMB, pUser, pLabel (friendly name), pBase (executable name)}
on topProcesses(sortFlag)
	set cmd to "LC_ALL=C ps " & sortFlag & " -o pid=,pcpu=,rss=,user=,comm= | awk '{p=$5; for(i=6;i<=NF;i++) p=p \" \" $i; n=p; sub(/.*\\//, \"\", n); a=\"\"; if (match(p, /[^\\/]+\\.app\\//)) a=substr(p, RSTART, RLENGTH-5); if (n ~ /WebKit\\.WebContent/) l=\"Safari web page (WebKit)\"; else if (a != \"\" && a != n) l=n \" - \" a; else l=n; printf \"%s|%d|%d|%s|%s|%s\\n\", $1, $2, $3/1024, $4, l, n}' | head -n 60"
	set rows to {}
	repeat with ln in paragraphs of (do shell script cmd)
		set f to my splitText(contents of ln, "|")
		if (count of f) >= 6 then
			set thePid to (item 1 of f) as integer
			set theBase to item 6 of f
			if thePid > 1 and theBase is not in protectedNames then
				set end of rows to {pPid:thePid, pCpu:((item 2 of f) as integer), pMB:((item 3 of f) as integer), pUser:(item 4 of f), pLabel:(item 5 of f), pBase:theBase}
			end if
		end if
	end repeat
	return rows
end topProcesses

on forceQuit(r, myName)
	set p to (pPid of r) as text
	-- Make sure the PID still belongs to the same program before killing it
	try
		set nowBase to do shell script "ps -p " & p & " -o comm= | sed 's#.*/##'"
	on error
		return "gone"
	end try
	if nowBase is not (pBase of r) then return "gone"
	try
		do shell script "kill -9 " & p
		return "ok"
	on error
		if (pUser of r) is not myName then
			try
				do shell script "kill -9 " & p with administrator privileges
				return "ok"
			end try
		end if
		return "failed"
	end try
end forceQuit

on level(pct)
	if pct >= criticalLevel then return "CRITICAL"
	return "HIGH"
end level

-- Counts how many checks in a row something has been over its limit (0 when it isn't)
on bumpStrike(fileName, isOver)
	set f to stateDir & fileName
	set n to 0
	if isOver then
		try
			set n to (do shell script "cat " & quoted form of f) as integer
		end try
		set n to n + 1
	end if
	do shell script "echo " & n & " > " & quoted form of f
	return n
end bumpStrike

on describe(r)
	return (pLabel of r) & "   |   CPU " & (pCpu of r) & "%   |   " & my memText(pMB of r) & "   |   PID " & (pPid of r)
end describe

on memText(mb)
	if mb >= 1024 then return (((round (mb * 10 / 1024)) / 10) as text) & " GB"
	return (mb as text) & " MB"
end memText

on pidFromChoice(s)
	set parts to my splitText(s, "PID ")
	return (last item of parts) as integer
end pidFromChoice

on firstN(theList, n)
	if (count of theList) <= n then return theList
	return items 1 thru n of theList
end firstN

on hasPid(theList, thePid)
	repeat with r in theList
		if (pPid of r) = thePid then return true
	end repeat
	return false
end hasPid

on isQuiet()
	set f to quoted form of (stateDir & "quiet_until")
	return (do shell script "test $(date +%s) -lt $(cat " & f & " 2>/dev/null || echo 0) && echo yes || echo no") is "yes"
end isQuiet

on setQuiet(mins)
	do shell script "echo $(( $(date +%s) + " & ((mins * 60) as integer) & " )) > " & quoted form of (stateDir & "quiet_until")
end setQuiet

on readLines(f)
	try
		return paragraphs of (do shell script "cat " & quoted form of f)
	on error
		return {}
	end try
end readLines

on writeLines(f, theLines)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to linefeed
	set t to theLines as text
	set AppleScript's text item delimiters to oldTID
	do shell script "printf '%s\\n' " & quoted form of t & " > " & quoted form of f
end writeLines

on joinText(theList, delim)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to delim
	set t to theList as text
	set AppleScript's text item delimiters to oldTID
	return t
end joinText

on splitText(t, delim)
	set oldTID to AppleScript's text item delimiters
	set AppleScript's text item delimiters to delim
	set parts to text items of t
	set AppleScript's text item delimiters to oldTID
	return parts
end splitText
