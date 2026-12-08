"""
Second pass: decides which scored threads are really worth Sherri's time.

Keyword scoring finds threads ABOUT real estate. That is not the same as a thread
worth replying to. On 8 Dec 2026 the 22 new threads included two-week-old
debates with 178 comments, a $3,095 apartment ad flagged "hot", Chronicle
articles and other agents' open-house roundups, and not one real prospect.

So after scoring, every thread is checked against a few plain rules. A thread
that trips one stays in the "Everything" view with the reason shown, but it is
never "Worth a reply" and never a "Possible client". Nothing is deleted.

Team Howe also does leasing, so an OWNER thinking of renting out a home is a
prospect and is lifted; a TENANT looking for an apartment is not.
"""

import re
import time
from urllib.parse import urlparse

# Listing and data sites: a link to one is usually a question about a home.
_LISTING_SITES = ("zillow.com", "redfin.com", "realtor.com", "compass.com",
                  "trulia.com", "homes.com", "movoto.com", "estately.com",
                  "reddit.com", "redd.it", "imgur.com")

_OWNER_RE = re.compile(
    r"\b(?:rent(?:ing)? out (?:my|our|the) (?:house|home|condo|place|unit|flat|apartment|property)"
    r"|(?:my|our) (?:tenant|tenants|rental property|rental unit|rental home)"
    r"|property manag(?:er|ers|ement)"
    r"|should (?:i|we) (?:rent|sell)\b"
    r"|rent (?:it |the (?:house|condo|place) )?(?:out )?or sell"
    r"|sell or rent"
    r"|become (?:a )?landlords?"
    r"|(?:lease|leasing) (?:out )?(?:my|our) (?:house|home|condo|place|unit))", re.I)

_RENTER_RE = re.compile(
    r"(?:\b(?:looking for|iso|seeking|searching for|need) (?:a |an )?(?:\d\s?b(?:r|d|ed)\b|studio|room|apartment|apt\b|place to rent|rental|1 ?bed|2 ?bed)"
    r"|\$\s?\d[\d,]{2,5}\s*/\s*(?:mo\b|month|\d+\s*(?:ft2|sq))"
    r"|\b\d{3,4}\s*(?:ft2|sq\.? ?ft)\b.{0,40}\$\s?\d[\d,]{3,5}"
    r"|\bfor rent\b|\blease takeover\b|\btake over (?:my|our) lease\b"
    r"|\b(?:studio|1br|2br|apartment|apt)\b.{0,60}\b(?:budget|/mo|per month)\b)", re.I)

# Someone weighing buying while renting ("rent is so expensive, should I just buy
# a condo?") is a buyer, not a renter, even though the post talks about rent.
_BUYER_RE = re.compile(
    r"\b(?:buy|buying|purchase|purchasing|down payment|mortgage|pre-?approv\w*|first[- ]time (?:home ?)?buyer)\b",
    re.I)

# Someone asking how to find an agent is worth Sherri's eyes even in a Bay-wide
# subreddit that never names the city: she can tell from the thread.
_AGENT_SEEK_RE = re.compile(
    r"\b(?:find|finding|looking for|need|choose|choosing|pick|picking|recommend\w*|interview\w*)\s+"
    r"(?:a |an |the |my |our )?(?:good |right |great |solid )?"
    r"(?:buyer'?s?'? |listing |seller'?s?'? |real estate )?(?:agent|realtor)s?\b", re.I)

_ROUNDUP_RE = re.compile(r"^\s*(?:open houses?\b|\[oc\]|weekly (?:market|open house))", re.I)


def load_reviews(path):
    """Claude's reviews (data/ai_reviews.json), written by a scheduled Claude task."""
    try:
        import json
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
        return data.get("reviews", data) if isinstance(data, dict) else {}
    except Exception:
        return {}


def triage(record, config, reviews=None):
    """Set record['verdict'], record['is_lead'] and record['triage'] in place."""
    rules = config.get("triage") or {}
    max_age = float(rules.get("reply_max_age_days", 5))
    crowded = int(rules.get("crowded_comments", 50))

    # Keep the keyword verdict so the pass can be re-run as the rules change.
    base = record.setdefault("base_verdict", record.get("verdict", "watch"))
    base_lead = record.setdefault("base_is_lead", bool(record.get("is_lead")))
    text = " ".join([record.get("title") or "", record.get("excerpt") or ""])

    reasons = []
    owner = bool(_OWNER_RE.search(text))

    agent_seek = bool(_AGENT_SEEK_RE.search(text))
    city_unknown = False
    if record.get("unplaced") or record.get("out_of_area"):
        if not (record.get("neighborhoods") or []):
            if agent_seek and not record.get("out_of_area"):
                city_unknown = True
            else:
                reasons.append("Not clearly San Francisco")
    created = record.get("created_utc") or 0
    if created and (time.time() - created) / 86400.0 > max_age:
        reasons.append("Older than {:g} days".format(max_age))
    if (record.get("comments") or 0) >= crowded:
        reasons.append("{}+ comments already".format(crowded))
    host = _host(record.get("external_url") or "")
    if host and not host.endswith(_LISTING_SITES):
        reasons.append("News or article link")
    if not owner and not _BUYER_RE.search(text) and _RENTER_RE.search(text):
        reasons.append("Renter looking for a place")
    if _ROUNDUP_RE.search(record.get("title") or ""):
        reasons.append("Roundup or data post")

    if reasons:
        record["verdict"] = "watch" if base == "hot" else base
        record["is_lead"] = False
    else:
        record["verdict"] = base
        record["is_lead"] = base_lead or owner or agent_seek
        if owner or agent_seek:
            record["verdict"] = "hot"
    record["triage"] = reasons
    record["owner_leasing"] = owner and not reasons
    record["city_unknown"] = city_unknown and not reasons

    # Claude's read of the thread, when there is one, has the last word: it
    # read the post the way Sherri would, which no keyword list can.
    review = (reviews or {}).get(record.get("id"))
    record["review"] = None
    if isinstance(review, dict) and "worth_reply" in review:
        record["review"] = {"worth_reply": bool(review.get("worth_reply")),
                            "kind": review.get("kind") or "",
                            "why": review.get("why") or ""}
        if review.get("worth_reply") and created and \
                (time.time() - created) / 86400.0 <= max_age:
            record["verdict"] = "hot"
            record["is_lead"] = review.get("kind") in ("buyer", "seller", "owner")
        else:
            record["verdict"] = "watch" if record.get("verdict") == "hot" else record.get("verdict")
            record["is_lead"] = False
    return record


def _host(url):
    try:
        host = urlparse(url).netloc.lower()
    except Exception:
        return ""
    return host[4:] if host.startswith("www.") else host
