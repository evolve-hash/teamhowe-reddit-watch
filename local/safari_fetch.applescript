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

	tell application "Safari"
		make new document with properties {URL:"about:blank"}
		delay 1
		-- Keep the window by its id: its name changes as soon as a page loads.
		set winId to id of front window
	end tell

	repeat with sub in subs
		set subName to sub as text
		set pageURL to "https://www.reddit.com/r/" & subName & "/new/"
		tell application "Safari" to set URL of current tab of window id winId to pageURL
		my waitForLoad(winId)
		delay (5 + (random number from 0 to 5))
		-- Scroll twice so the feed loads more than its first 25 posts.
		repeat 2 times
			tell application "Safari" to do JavaScript "window.scrollTo(0, document.body.scrollHeight);" in current tab of window id winId
			delay (3 + (random number from 0 to 3))
		end repeat
		tell application "Safari" to set result_json to do JavaScript extractJS in current tab of window id winId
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
