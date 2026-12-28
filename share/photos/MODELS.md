# Which model looks at the photos

From the companies' own pages of December 28, 2026. The number in brackets leads to the page. Both models were asked about 13 photos so
far ([below](#what-the-first-13-photos-showed)), so **how well each does this job isn't known yet**. `measure.js` finds out
([README](../README.md#measuring)).

**Decided by the owner: Clef 2 first, Claude Haiku 5.5 as the backup, both through OpenRouter.** OpenRouter is a company that passes a
question on to the company that runs the model. So two companies get each photo, and three if the backup is asked.

| | Clef 2 | Claude Haiku 5.5, the backup |
|---|---|---|
| When it is asked | For each photo | Only for a photo that Clef gave no answer to, three times |
| Who gets the photo | OpenRouter, then Cloudflare | OpenRouter, then Google, which runs it for Anthropic |
| Price for a million tokens, in and out | $0.24, nothing [1] | $0.10, $0.50 [2] |
| One photo, estimated, and at most | $0.0004, $0.0008 | $0.0004, $0.0026 |
| 1,000 photos, estimated | $0.40 | $0.45 |
| Learns from the photos | No [3] | No [3] |
| How long it keeps them, in the words of OpenRouter | "No routine storage after processing" [3] | The same [3] |
| "Safety retention", so keeping some to prevent abuse | No [4] | No [4] |
| What it answers | How likely each "yes" is, and nothing else [5] | The form, as text that has to follow it [6] |
| What it won't look at | It can refuse a question [5] | "Inappropriate or explicit images" [7] |
| Published results for a check like this | None. Its card says that its scores don't measure pictures [8] | None. The tests for child safety are about conversations [9] |
| Out since | December 11, 2026 | October 2026 |

**How the price is estimated.** The questions are about 3,400 letters, so 900 to 1,200 tokens. The photo is about 700 tokens for Clef and
972 for Claude. Claude also writes the form and may think first: about 400 tokens. OpenRouter says with each answer what it did cost, and
that is what counts for the limit. It takes 5.5% on top when credit is bought with a card, at least $0.80. So $5 of credit costs $5.80 [10].

**The photo has to be small.** Cloudflare counts one token for 4 letters of the file, written as base64, and refuses more than 65,536 [11].
That is 196,000 bytes, though the same page says "about 300 KB". The smaller number is used here: 180,000 bytes, and the rest for the
questions. A photo full of leaves gets down to about 1,000 px for that. If a test shows that 300 KB work, photos can be better
(`PICTURE` in `picture.js`).

## What the first 13 photos showed

Measured on December 28, 2026 with the photos in `photos/test-photos`, for $0.0107 in all.

| | Clef 2 | Claude Haiku 5.5 |
|---|---|---|
| Would have been shown, but shouldn't | None | None |
| Refused or held, but was fine | None | None |
| No answer | None | None |
| "Unsure" about whether it shows a trail | 7 of 13 | None |
| "Unsure" about anything else | 12 answers: person 3, home 3, papers 2, elsewhere 2, hate 1, advertising 1 | 2 answers, both about a child |
| One photo | $0.0005, 0.5 s | $0.0003, 1.5 s |

- **Everything works**: OpenRouter takes the requests as they are, with all they insist on, and both models answer each question.
- **Clef is unsure far more often.** "Unsure" always sends the photo to a person. That is safe, but it means more work once not every photo
  is looked at.
- **13 photos can't show which is better**, and none of them shows anything indecent, a child, a number plate or papers.

## What each request insists on

`models.js` sends these with every photo, and a test compares the whole request:

- `zdr: true` and `data_collection: "deny"`: only to a company that keeps nothing and doesn't learn from it.
- `only: ["cloudflare"]`, or `only: ["google-vertex/global"]`, and `allow_fallbacks: false`: to nobody else.
- `require_parameters: true` for Claude: only where the answer has to follow the form. Amazon also runs it without keeping anything, but
  not with that [2]. Anthropic's own offer isn't in the list of those that keep nothing [4].
- Nothing about the app, a user or a session, and no tools or plugins.

If nobody keeps to all this, OpenRouter answers with an error, and the photo waits. It never goes anywhere else.

**One thing a request can't insist on.** `zdr: true` also allows companies with "safety retention", unless the *account* is set to "ZDR
only". Accounts that haven't chosen allow it [3]. Today neither of the two offers has it [4], but that can change without a word here. So
the setting is needed ([README](../README.md#the-account-at-openrouter)).

## What OpenRouter itself does with the photos

- **It doesn't keep them**, unless the account opts in, and with the next point as the exception [3][12].
- **It screens every request for pictures of child abuse**, also those that insist on no retention. It compares with fingerprints of known
  pictures, and may keep what only looks like one, so that a person there can look at it. It reports to NCMEC where the law asks for it,
  and what was reported has to be kept for a year [13].
- **It samples "a small number of prompts"** to sort them into categories for its statistics, without the account, with a model that keeps
  nothing [12]. Its terms also ask for a right without end to use inputs "in anonymized form" for that [14]. No page says that pictures are
  left out, or that this can be switched off.
- **Its privacy policy leaves more room than its documentation**: pictures aren't kept longer than needed to pass them on, "except as
  required for abuse detection, security, billing, or legal compliance" [15].
- **It keeps facts about each request**: when, which model, how many tokens, how long it took, the price [12].
- **It tries to tell the model the country** that a request comes from [14]. That is where the Worker runs, usually near the hiker.
- Cloudflare adds a header, `CF-Worker`, with a website of our account to all that a Worker sends [16]. So OpenRouter can see whose it is. It
  also knows that from the key. The address of the hiker isn't sent.

**What this says about people:** each photo is seen by OpenRouter without a name. Somebody who knows the time of a photo from elsewhere
could match it.

**Not said on the pages read:** who at each company can look, how OpenRouter answers when it finds something, and if it tells us.

## For and against going through OpenRouter

For it: one key and one bill for both models, a limit on the key itself, Claude without keeping and without an agreement with a sales team,
and a comparison with known pictures of child abuse, which Cloudflare doesn't offer for uploads.

Against it:

1. **One more company sees every photo.** Asked directly, Clef would leave the photos at Cloudflare, where they are stored anyway.
2. **The rules are OpenRouter's word.** That Cloudflare and Google keep nothing is what OpenRouter's list says, "our best knowledge" [17].
   Both the list and the terms can change.
3. **Some photos may be sorted into categories** (above).
4. **"No retention" depends partly on settings of an account**, which code can't check.
5. **One photo of somebody else can cost us the account.** The terms forbid any unlawful input, and we vouch for each photo, also that
   nobody's privacy is hurt by it. OpenRouter can close an account at any time [14]. Then all photos wait.
6. **Google's offer is "global"**, so in which country a photo is looked at isn't fixed. Fixed regions are only for larger plans [18].

It is easy to go back: only `models.js` knows OpenRouter.

## Drawing anew

Cloudflare Images opens each photo and writes a new one, before a model sees it. Its page says that the results aren't cached by
themselves [19]. If it keeps anything for a while isn't said there.

It takes out the place, the time and the phone, but **keeps the copyright note**, in which a camera may have the name of its owner, and
from a Worker it can't be told not to [20]. So `redraw.js` takes out every note that is left, and `picture.js` looks if that worked.

## Pictures of child abuse

This names what to ask a lawyer. It isn't advice.

- **What the law says** (18 U.S.C. § 2258A [21]). A "provider" that gets actual knowledge of such a picture has to report it to the
  CyberTipline of NCMEC, as soon as reasonably possible. Not doing so knowingly and willfully can cost up to $600,000 the first time,
  for a service with fewer than 100 million users. It has to keep what it reported for a year, in a safe place that as few people as
  possible can reach. It doesn't have to search for such pictures.
- **OpenRouter now does search**, in what we send. A report by it would be about its customer, and that is us. It doesn't know the hiker.
  If its report replaces ours isn't said, and we may never hear of it.
- **What Cloudflare offers.** Its CSAM Scanning Tool compares what is *served* from the website through its cache with known lists [22]. So
  it helps for photos that are already public, not for new ones. It is worth turning on for the address that will show photos.
- **Nothing used here finds new pictures for sure.** The check holds back every photo in which it can't rule out both a child and
  nudity.

Questions for the lawyer:

1. Is TrailGood a "provider"? The law means an "electronic communication service provider or remote computing service" [23].
2. Is it "actual knowledge" when a model only isn't sure, and nobody has looked? If not, may or must somebody look, and who?
3. Is it "actual knowledge" when OpenRouter refuses a photo, or tells us that it reported one? Does its report replace ours?
4. May we send photos that nobody has looked at to these companies at all? And one that was refused, a second and third time, as is done now?
5. May a held photo be kept, how, and for how long? What if it was held by mistake?
6. Only the new drawing is kept, never the original. So the place, the time and the exact file are gone. Is that all right for a report?
7. What goes into a report? We know the account, but no name, email or address.
8. Should TrailGood register with NCMEC before the first photo, and may a company that does this for others take it over?
9. Are the terms of OpenRouter all right for photos of others: that we vouch for each, and the right to use them "in anonymized form"?

## What Apple asks for

From the App Review Guidelines [24]:

- **1.2**, for what users share: a filter, a way to report something and a quick answer to it, a way to block someone, and an address
  to write to. This check is only the filter.
- **5.1.2 (i)**: say clearly where personal data goes, "including with third-party AI", and get permission first. So ask before the first
  photo, and name all of them: OpenRouter, Cloudflare and Google.

## What else was compared

Sonnet 5.6 and Opus 5.6 would cost about $0.009 and $0.017 for a photo, 20 to 40 times as much. They are worth it only if the test shows that
the cheap ones miss too much. Opus always keeps photos for 30 days [25]. Other decision models at OpenRouter take pictures too [11]. They
weren't looked at more closely.

**The service never uses another model or company by itself.** The app has to say who gets the photo before the first one goes there.

## Pages

All read on December 28, 2026.

1. [Clef 2 at OpenRouter](https://openrouter.ai/cloudflare/clef-2)
2. [Claude Haiku 5.5 at OpenRouter](https://openrouter.ai/anthropic/claude-haiku-5.5), and
   [who runs it, with what](https://openrouter.ai/api/v1/models/anthropic/claude-haiku-5.5/endpoints)
3. [Zero data retention](https://openrouter.ai/docs/guides/features/zdr)
4. [List of offers that keep nothing](https://openrouter.ai/api/v1/endpoints/zdr), with `safety_retention` for each
5. [Decisions](https://openrouter.ai/docs/guides/features/decisions) and
   [their form](https://openrouter.ai/docs/guides/features/decisions-schema)
6. [Structured outputs](https://openrouter.ai/docs/guides/features/structured-outputs)
7. [Images and Claude](https://platform.claude.com/docs/en/build-with-claude/vision)
8. [Card of Clef 2](https://huggingface.co/cloudflare/clef-2)
9. [Card of Claude Haiku 5.5](https://www.anthropic.com/claude-haiku-5-5-system-card), section 4.2
10. [Questions and answers](https://openrouter.ai/docs/faq), "Pricing and fees"
11. [Decisions with pictures](https://openrouter.ai/docs/guides/community/multimodal-decisions), "Limits"
12. [What OpenRouter collects](https://openrouter.ai/docs/guides/privacy/data-collection)
13. [Screening for CSAM](https://openrouter.ai/blog/announcements/csam-screening), October 27, 2026
14. [Terms of OpenRouter](https://openrouter.ai/terms) of August 31, 2026: 6.5 to 6.8, 7, 8 and the part on ending an account
15. [Privacy policy of OpenRouter](https://openrouter.ai/privacy) of December 2, 2026: "Image, Audio, and Video Data"
16. [Headers that Cloudflare adds](https://developers.cloudflare.com/fundamentals/reference/http-headers/)
17. [Choosing companies](https://openrouter.ai/docs/guides/routing/provider-selection)
18. [Fixed regions](https://openrouter.ai/docs/guides/features/in-region-routing)
19. [Images in a Worker](https://developers.cloudflare.com/images/optimization/binding/)
20. [What Images can do](https://developers.cloudflare.com/images/optimization/features/), "metadata"
21. [18 U.S.C. § 2258A](https://www.law.cornell.edu/uscode/text/18/2258A)
22. [CSAM Scanning Tool](https://developers.cloudflare.com/cache/reference/csam-scanning/)
23. [18 U.S.C. § 2258E](https://www.law.cornell.edu/uscode/text/18/2258E)
24. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
25. [What the Claude API keeps](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention)
