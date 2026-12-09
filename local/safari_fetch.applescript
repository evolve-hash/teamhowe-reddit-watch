-- Reads the /new page of each subreddit in Safari, as the signed-in user sees
-- it, and saves the posts on it as one JSON file per subreddit.
--
--   osascript local/safari_fetch.applescript <out-dir> <sub1> <sub2> ...
--
-- Needs, once:
--   Safari > Settings > Advanced > "Show features for web developers", then
--   Develop > "Allow JavaScript from Apple Events".
--   macOS will also ask once to let Terminal (or bash) control Safari: Allow.
--
-- Uses its own Safari window and closes it at the end, so your own tabs are
-- left alone. Waits a few seconds on every page, like a person reading.

on run argv
	if (count of argv) < 2 then error "usage: safari_fetch.applescript <out-dir> <subreddit>..."
	set outDir to item 1 of argv
	set subs to items 2 thru -1 of argv

	set extractJS to "(function(){var out=[];document.querySelectorAll('shreddit-post').forEach(function(p){function g(a){return p.getAttribute(a);}if(p.hasAttribute('promoted')||g('is-promoted')==='true'||g('post-type')==='ad')return;var b=p.querySelector('[slot=\"text-body\"]');var f=p.querySelector('shreddit-post-flair');out.push({id:g('id')||g('thingid'),title:g('post-title'),author:g('author'),permalink:g('permalink'),created:g('created-timestamp'),score:g('score'),comments:g('comment-count'),subreddit:g('subreddit-prefixed-name'),url:g('content-href'),domain:g('domain'),nsfw:p.hasAttribute('nsfw'),flair:f?f.innerText.trim():'',body:b?b.innerText.trim().slice(0,3000):''});});return JSON.stringify({title:document.title,url:location.href,feed:!!document.querySelector('shreddit-feed,shreddit-post'),posts:out});})()"

	-- Reddit search results ("q:<sub>:<term>" arguments). No shreddit-post here:
	-- each result is a search-post-unit whose tracking JSON holds id, title,
	-- author and subreddit; the time and the vote/comment counts sit beside it.
	set searchJS to "(function(){var out=[];document.querySelectorAll('[data-testid=\"search-post-unit\"]').forEach(function(u){var a=u.querySelector('a[data-testid=\"post-title\"]');var t=u.querySelector('search-telemetry-tracker');var ctx={};try{ctx=JSON.parse(t.getAttribute('data-faceplate-tracking-context'))}catch(e){}var p=ctx.post||{};var nums=[].map.call(u.querySelectorAll('faceplate-number'),function(n){return n.getAttribute('number')});var ts=u.querySelector('faceplate-timeago');if(!p.id||!a)return;out.push({id:p.id,title:p.title||a.getAttribute('aria-label'),author:(ctx.profile||{}).name||'',permalink:a.getAttribute('href'),created:ts?ts.getAttribute('ts'):'',score:nums[0]||null,comments:nums[1]||null,subreddit:'r/'+((ctx.subreddit||{}).name||''),nsfw:!!p.nsfw,body:''});});return JSON.stringify({title:document.title,url:location.href,feed:!!document.querySelector('[data-testid=\"search-post-unit\"],search-results-page-tabs'),posts:out});})()"

	tell application "Safari"
		make new document with properties {URL:"about:blank"}
		-- Keep the window by its id: its name changes as soon as a page loads.
		set winId to id of front window
		-- Hidden: Safari keeps loading and running the page, but nothing pops
		-- up on screen and the app you are using stays in front.
		set visible of window id winId to false
		delay 1
	end tell

	repeat with sub in subs
		set subName to sub as text
		set isSearch to (subName starts with "q:")
		if isSearch then
			set AppleScript's text item delimiters to ":"
			set parts to text items of subName
			set AppleScript's text item delimiters to ""
			set searchSub to item 2 of parts
			set searchTerm to item 3 of parts
			set pageURL to "https://www.reddit.com/r/" & searchSub & "/search/?q=" & my urlEncode(searchTerm) & "&type=posts&sort=new"
			set subName to searchSub & "__search__" & my slug(searchTerm)
		else
			set pageURL to "https://www.reddit.com/r/" & subName & "/new/"
		end if
		tell application "Safari" to set URL of current tab of window id winId to pageURL
		my waitForLoad(winId)
		delay (5 + (random number from 0 to 5))
		-- Scroll twice so the feed loads more than its first 25 posts.
		if isSearch then
			set scrolls to 0
		else
			set scrolls to 2
		end if
		repeat scrolls times
			tell application "Safari" to do JavaScript "window.scrollTo(0, document.body.scrollHeight);" in current tab of window id winId
			delay (3 + (random number from 0 to 3))
		end repeat
		if isSearch then
			tell application "Safari" to set result_json to do JavaScript searchJS in current tab of window id winId
		else
			tell application "Safari" to set result_json to do JavaScript extractJS in current tab of window id winId
		end if
		my writeText(outDir & "/" & subName & ".json", result_json)
		-- Pause between subreddits so the visits are spread out.
		delay (8 + (random number from 0 to 12))
	end repeat

	tell application "Safari"
		try
			close window id winId
		end try
	end tell
end run

on waitForLoad(winId)
	repeat 40 times
		delay 1
		try
			tell application "Safari" to set state to do JavaScript "document.readyState" in current tab of window id winId
			if state is "complete" then return
		end try
	end repeat
end waitForLoad

on writeText(posixPath, txt)
	set f to open for access (POSIX file posixPath) with write permission
	try
		set eof of f to 0
		write txt to f as «class utf8»
	end try
	close access f
end writeText

on urlEncode(txt)
	return do shell script "python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1].replace(chr(95),chr(32))))' " & quoted form of txt
end urlEncode

on slug(txt)
	return do shell script "python3 -c 'import sys,re;print(re.sub(r\"[^a-z0-9]+\",\"-\",sys.argv[1].replace(chr(95),chr(32)).lower()).strip(\"-\"))' " & quoted form of txt
end slug
