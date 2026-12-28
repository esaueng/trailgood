# Which model looks at the photos

Compared on December 28, 2026, from the companies' own pages of that day. The number in brackets leads to the page. Nothing was
asked of any model yet, so **how well each does this job isn't known**. `measure.js` finds out ([README](../README.md#measuring)).

**Recommended: Clef 2, at Cloudflare. To fall back to: Claude Haiku 5.5, at Anthropic.** Both only if a test with real photos shows
that they are good enough.

| | Clef 2 | Claude Haiku 5.5 | Claude Sonnet 5.6 | Claude Opus 5.6 |
|---|---|---|---|---|
| Who gets the photo | Cloudflare, where it already is | Anthropic too | Anthropic too | Anthropic too |
| Price for a million tokens, in and out | $0.24, nothing [1][2] | $0.10, $0.50 [3] | $2, $10 [3] | $4, $20 [3] |
| One photo of 1,000 by 750 px, estimated | $0.0004 | $0.0004 | $0.009 | $0.017 |
| 1,000 photos, estimated | $0.40 | $0.45 | $9 | $17 |
| Learns from the photos | No [4] | No [5][6] | No [5][6] | No [5][6] |
| How long it keeps them | Not after the answer. Except for what the law or its own duties ask [4] | Up to 30 days. Up to 2 years if its safety check flags one [7][5] | The same | 30 days, always [5] |
| Without keeping, for a small account | Yes, for everyone [4] | Only by agreement with its sales team [5] | The same | Only if Anthropic says yes to it [5] |
| What it answers | How likely each "yes" is, and nothing else [8] | The form, as text that has to follow it [9] | The same | The same |
| What it won't look at | Nothing is written about that | "Inappropriate or explicit images" [10] | The same | The same |
| Known pictures of child abuse | Not compared with a list | Compared with NCMEC's list, and reported with the account [11] | The same | The same |
| Published results for a check like this | None. Its card says that its scores don't measure pictures [12] | None. The tests for child safety are about conversations [13] | None found | None found |
| Out since | December 11, 2026 [14] | October 2026 | | |

**How the price is estimated.** The questions are about 3,400 letters, so 900 to 1,200 tokens. The photo is about 700 tokens for Clef
(one for each 32 px, at most 1,027 [1]) and 972 for Claude (one for each 28 px [10]). Claude also writes the form and may think first:
about 400 tokens. Only a real answer says how many it is. At Cloudflare 10,000 "neurons" a day are free [2], which is about 270 photos.

**Who can look at the photos** isn't said on the pages read, of either company. Two pages of Anthropic also don't agree: one says that
content isn't kept by default [5], the other that it is deleted within 30 days [7]. Plan with the longer one, and ask before using it.

## Why Clef 2

- **The photo goes to nobody else.** It would be stored at Cloudflare anyway. No second company, contract or key.
- **It isn't kept**, and that needs no agreement.
- **It can't write.** Words in a photo can at most move its numbers. They can't make it say anything.
- **Its numbers can be tuned.** How sure it has to be for a "no" is a number in `models.js`, and can be set for the photos that hikers
  send. Claude only says one of three words.
- It costs next to nothing, like Haiku.

**Against it:** it is two weeks old, and nobody has published how well it understands photos. It may be too weak for a small number
plate or a face at the edge. It also has no list of known pictures of child abuse.

## Why Haiku 5.5 after it

It costs the same, and its maker compares each picture with NCMEC's list. But the photo goes to a second company that may keep it for
30 days, and it may refuse to look at some. Those are held here after three tries, and somebody has to decide what happens with them.

Sonnet and Opus cost 20 to 40 times as much. They are worth it only if the test shows that the cheap ones miss too much. Then ask
again before sending photos to them. Opus always keeps them for 30 days.

Other models at Cloudflare (Moondream 3.1, Qwen 3.8, Llama 4 Scout, and others [15]) write text, so they have no advantage over these
two for a fixed form. They weren't looked at more closely.

**The service never changes the model by itself.** The app has to say who gets the photo before the first one goes there.

## Pictures of child abuse

This names what to ask a lawyer. It isn't advice.

- **What the law says** (18 U.S.C. § 2258A [16]). A "provider" that gets actual knowledge of such a picture has to report it to the
  CyberTipline of NCMEC, as soon as reasonably possible. Not doing so knowingly and willfully can cost up to $600,000 the first time,
  for a service with fewer than 100 million users. It has to keep what it reported for a year, in a safe place that as few people as
  possible can reach. It doesn't have to search for such pictures.
- **What Cloudflare offers.** Its CSAM Scanning Tool compares what is *served* from the website through its cache with known lists, blocks
  a match and sends a mail each day [17]. So it helps for photos that are already public, not for new ones that wait. It is worth
  turning on for the address that will show photos. It says itself that reporting stays the owner's duty.
- **Nothing used here finds new pictures for sure.** The check holds back every photo in which it can't rule out both a child and
  nudity.

Questions for the lawyer:

1. Is TrailGood a "provider"? The law means an "electronic communication service provider or remote computing service" [18].
2. Is it "actual knowledge" when a model only isn't sure, and nobody has looked? If not, may or must somebody look, and who?
3. May the photo be kept until then, how, and for how long? What if it was held by mistake?
4. What goes into a report? We know the account, but no name, email or address.
5. Should TrailGood register with NCMEC before the first photo, and may a company that does this for others take it over?

## What Apple asks for

From the App Review Guidelines [19]:

- **1.2**, for what users share: a filter, a way to report something and a quick answer to it, a way to block someone, and an address
  to write to. This check is only the filter.
- **5.1.2 (i)**: say clearly where personal data goes, "including with third-party AI", and get permission first. So ask before the
  first photo, and name the company. Do so for Cloudflare too: whether it counts as a third party there isn't said.

## Pages

All read on December 28, 2026.

1. [Clef 2](https://developers.cloudflare.com/workers-ai/models/clef-2/)
2. [Prices of Workers AI](https://developers.cloudflare.com/workers-ai/platform/pricing/)
3. [Prices of Claude](https://platform.claude.com/docs/en/about-claude/pricing)
4. [What Workers AI does with data](https://developers.cloudflare.com/workers-ai/platform/data-usage/)
5. [What the Claude API keeps](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention)
6. [Whether Anthropic learns from data sent by the API](https://privacy.claude.com/en/articles/7996875-can-you-delete-data-that-i-sent-via-api)
7. [How long Anthropic stores data of organizations](https://privacy.claude.com/en/articles/7996866-how-long-do-you-store-my-organization-s-data)
8. [Decision models](https://developers.cloudflare.com/workers-ai/concepts/decision-models/)
9. [Structured outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs)
10. [Images and Claude](https://platform.claude.com/docs/en/build-with-claude/vision)
11. [How Anthropic finds and reports CSAM](https://support.claude.com/en/articles/9020328-csam-detection-and-reporting). It says
    "first-party services", and doesn't name the API
12. [Card of Clef 2](https://huggingface.co/cloudflare/clef-2)
13. [Card of Claude Haiku 5.5](https://www.anthropic.com/claude-haiku-5-5-system-card), section 4.2
14. [Clef 2 is out](https://developers.cloudflare.com/changelog/post/2026-12-11-clef-2-workers-ai/)
15. [Models of Workers AI](https://developers.cloudflare.com/workers-ai/models/)
16. [18 U.S.C. § 2258A](https://www.law.cornell.edu/uscode/text/18/2258A)
17. [CSAM Scanning Tool](https://developers.cloudflare.com/cache/reference/csam-scanning/)
18. [18 U.S.C. § 2258E](https://www.law.cornell.edu/uscode/text/18/2258E)
19. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
