# Which model looks at the photos

From Cloudflare's own pages of January 2, 2027. The number in brackets leads to the page. The model was asked about 13 photos so far
([below](#what-the-first-13-photos-showed)), so **how well it does this job isn't known yet**. `measure.js` finds out ([README](../README.md#measuring)).

**Decided by the owner on January 2, 2027: Clef 2, asked directly at Cloudflare, and nobody else.** It is set to be very careful, and the owner approves each photo before others see it. Until then the plan was to
ask it through OpenRouter, with Claude Haiku 5.5 at Google as a backup. Nothing of that was ever live, and [why it changed](#why-not-through-openrouter) is below.

| | Clef 2 |
|---|---|
| Who gets the photo | Cloudflare, which stores the photos anyway |
| Price for a million tokens | $0.24 in, nothing out [1] |
| One photo, measured, and at most | $0.0005, $0.0007 |
| 1,000 photos, measured | $0.50. The first 10,000 "neurons" of each day are free [2], and that is about 220 photos |
| Learns from the photos | No [3] |
| How long it keeps them | "Only for as long as needed to provide the service" [3] |
| What it answers | How likely each "yes" is, and nothing else [1] |
| What it won't look at | Cloudflare names nothing |
| Published results for a check like this | None. Its card says that its scores don't measure pictures [8] |
| Out since | December 11, 2026 |

**What Cloudflare keeps all the same** [3]: facts about each request, such as the account, the model, when, how large and how many tokens, without the photo. And it may look at a photo or keep one where the law asks for it. Its
rules for AI say that it "reports apparent child sexual abuse material to the appropriate authorities", and can suspend an account at once when it is about the safety of children [4]. It doesn't say that it looks through what
the model gets.

**Nothing in between.** Cloudflare's AI Gateway keeps what goes through it, unless that is switched off. `models.js` doesn't use it, and a test compares the whole request.

**The size.** The model takes pictures of up to 16 MB and makes them smaller itself, to about 1,024 tokens [1]. One of 1 MB was tried and gave the same answers as the small one. Photos are still only 180 KB, so that phones can
get many of them ahead of time.

## How careful it is

For each question Clef says how likely a "yes" is, from 0 to 1. Two numbers for each question make a word of that: "no", "unsure", so that a person is warned, or "yes", and then the photo is refused.

**The numbers are a secret**, `LIMITS`, and aren't in here ([README](../README.md#how-careful-the-check-is)). Who knows them could change a bad picture at home until nobody is warned about it. What everybody may know:

- **For nudity, violence, hate and a child a hint is enough.** If a child and nudity can both not be ruled out, the photo is [held](../README.md#what-is-held).
- **For the rest a warning is enough**, as a person looks at each photo anyway, and only what is clear is refused. A sign at a closed trail looks a lot like "a home" to the model, and is just what others need.
- **They are never looser than on January 2, 2027.** Until that day they stood here. `limits.js` has those, and takes nothing above them.
- **They are a choice, and not measured.** None of the photos shows anything indecent, hateful, violent or a child, and none ever will. So nobody can say here how high a bad one comes, or what is missed.
- **They cost good photos.** Somebody in a swimsuit or with a hunting rifle may be refused. Look at how often that happens, and only then change the numbers.
- **A secret only makes it harder.** Who sends many photos can find out from which are refused about where a limit is. What they don't hear is whether somebody was warned. So what protects others is the person who looks.

Don't write down here how near a photo came to a limit, or for which question one was warned about.

## What the first 13 photos showed

Measured on January 2, 2027 with the photos in `photos/test-photos` and the limits that are used now, three times, for $0.0064 each time.

| | |
|---|---|
| Came without a warning, but shouldn't be shown | None |
| Refused or held, but was fine | None |
| No answer | None |
| Warned about, but was fine | 2 or 3 |
| One photo | $0.0005, 0.5 s |

- **The answers are a little different each time**, by about 0.01. The model is never quite sure that there is no child and no nudity, also where there is only wood. With limits that were just a little lower still, a boardwalk
  without anybody on it was held once. A false alert like that stops everything until somebody has looked at it.
- **Two men of 1903 whose faces can be seen** didn't come high for "a face". So it can miss one, and only the low limit caught it. The phone blurs faces before that, and a person looks after it.
- **13 photos show that everything works, and not how good it is.**

## Why not through OpenRouter

OpenRouter passes a question on to the company that runs the model. Against that spoke:

1. **One more company sees every photo**, and a third one each that the backup gets.
2. **That nobody keeps them was only OpenRouter's word**, and depended partly on settings of an account, which code can't check.
3. **One photo of somebody else could cost the account.** Its terms make us vouch for each photo, and forbid any unlawful one.
4. **Some photos could be sorted into categories** for its statistics.

What is lost:

- **OpenRouter compares each picture with known pictures of child abuse**, and Cloudflare doesn't offer that for uploads ([below](#pictures-of-child-abuse)). NCMEC, the IWF and Microsoft have such lists, and ask for an application. To be
  looked at before this is for everybody.
- **There is no backup.** When Cloudflare has no answer, photos wait.

## Drawing anew

Cloudflare Images opens each photo and writes a new one, before the model sees it. Its page says that the results aren't cached by
themselves [19]. If it keeps anything for a while isn't said there.

It takes out the place, the time and the phone, but **keeps the copyright note**, in which a camera may have the name of its owner, and
from a Worker it can't be told not to [20]. So `redraw.js` takes out every note that is left, and `picture.js` looks if that worked.

## Pictures of child abuse

**This is research of January 1, 2027, and not legal advice.** It says what was found, and how TrailGood goes by it. What is left open for a lawyer is at the end.

- **We act as a "provider" from the first photo on.** The law means an "electronic communication service provider or remote computing service" [23]. A service that stores photos for people is most likely one, and
  acting as one is the safe side.
- **The duty begins with actual knowledge.** A provider that gets actual knowledge of such a picture has to report it to the CyberTipline of NCMEC, as soon as reasonably possible [21]. Not doing so knowingly and
  willfully can cost up to $600,000 the first time and $850,000 after that, for a service with fewer than 100 million users.
- **It isn't only about such pictures.** Enticing or trafficking a child has to be reported too [21], and a law of December 30, 2026 adds more, about threats and blackmail online [28]. From when each part of it counts isn't clear, so go by all of it now.
- **There is no duty to search**, or to watch anybody [21].
- **A model that is unsure is probably not knowledge yet.** That is why a person looks soon, and doesn't leave it lying there. Each held photo is an alert, and after 72 hours without an answer no other photo comes in
  ([README](../README.md#what-is-held)).
- **A refusal by the model is a weak sign.** It may refuse for many reasons. It holds the photo all the same, at the first time. **A notice by Cloudflare that it found or reported something is a strong
  one**: then report it without waiting.
- **A report by Cloudflare would be about its customer**, and that is us. It doesn't know the hiker. So **its report doesn't replace ours**, and we may never hear of it.
- **What goes into a report:** our own contact details are needed: address, phone, email and a person. What we know of the hiker may go in, and doesn't have to [21]. We know the account, the trail, the place and the times, and no name, email or address.
- **Keep it for a year after the report**, with what else is there and helps to understand it, in a safe place that as few people as possible can reach [21]. So the account and its other photos are kept too.
  How it is kept has to fit the NIST Cybersecurity Framework [21, 29]. Nobody has gone through that list for this storage yet.
- **Who reports and keeps as the law says is protected** from claims about just that, unless it was done on purpose for something else, or recklessly. In return as few people as possible may have access, and a picture has to be
  destroyed when the police ask for it [26], also before the year is over. `held.js` can't do that yet.
- **For anybody else who has such a picture**, it is a defense to have had fewer than three, and to have destroyed or reported them at once, without letting anybody but the police see them [27]. That is no plan
  for a service. It shows that looking, deciding and deleting have to be quick, and that no copies are made.
- **What Cloudflare offers.** Its CSAM Scanning Tool compares what is *served* from the website through its cache with known lists [22]. So
  it helps for photos that are already public, not for new ones. Our pictures aren't cached, so it wouldn't see them either.
- **Nothing used here finds new pictures for sure.** The check holds back every photo in which it can't rule out both a child and
  nudity.

Left open for a lawyer:

1. Does just this procedure protect the operator, by federal law and by the law of Michigan: holding, one person looking, then deleting or reporting?
2. Do the terms of Cloudflare allow that we have its model look at photos that nobody has looked at yet?
3. What to do when one office says to keep a picture, and another one to destroy it?

## What Apple asks for

From the App Review Guidelines [24]:

- **1.2**, for what users share: a filter, a way to report something and a quick answer to it, a way to block someone, and an address
  to write to. This check is only the filter.
- **5.1.1**: a privacy policy, in the app and in App Store Connect, that says what is collected and how, what for, who gets it, how long it stays, and how to take a yes back and have it all deleted. Ask before collecting anything,
  take no more than is needed, and let people delete their account in the app.
- **5.1.2 (i)**: say clearly where personal data goes, "including with third-party AI", and get permission first. So ask before the first
  photo, and name Cloudflare.

## What else was compared

- **Claude Haiku 5.5**, through OpenRouter and with the same 13 photos, on December 28, 2026: $0.0003 and 1.5 s for a photo, nothing slipped through, and it was unsure only twice. It would be a second company.
- **Sonnet 5.6 and Opus 5.6** would cost about $0.009 and $0.017 for a photo, 20 to 40 times as much. They are worth it only if a larger test shows that Clef misses too much. Opus always keeps photos for 30 days [25].

**The service never uses another model or company by itself.** The app has to say who gets the photo before the first one goes there.

## Pages

1 to 4 were read on January 2, 2027, 21, 23, 24 and 26 to 29 on January 1, 2027, and the others on December 28, 2026.

1. [Clef 2 at Cloudflare](https://developers.cloudflare.com/ai/models/@cf/cloudflare/clef-2/)
2. [Prices of Workers AI](https://developers.cloudflare.com/workers-ai/platform/pricing/)
3. [What Workers AI does with data](https://developers.cloudflare.com/workers-ai/platform/data-usage/)
4. [Cloudflare's rules for AI](https://www.cloudflare.com/service-specific-terms-other-terms/), 7.4
8. [Card of Clef 2](https://huggingface.co/cloudflare/clef-2)
19. [Images in a Worker](https://developers.cloudflare.com/images/optimization/binding/)
20. [What Images can do](https://developers.cloudflare.com/images/optimization/features/), "metadata"
21. [18 U.S.C. § 2258A](https://www.law.cornell.edu/uscode/text/18/2258A)
22. [CSAM Scanning Tool](https://developers.cloudflare.com/cache/reference/csam-scanning/)
23. [18 U.S.C. § 2258E](https://www.law.cornell.edu/uscode/text/18/2258E)
24. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
25. [What the Claude API keeps](https://platform.claude.com/docs/en/manage-claude/api-and-data-retention)
26. [18 U.S.C. § 2258B](https://www.law.cornell.edu/uscode/text/18/2258B)
27. [18 U.S.C. § 2252A (d)](https://www.law.cornell.edu/uscode/text/18/2252A)
28. [James T. Woods Act](https://www.govinfo.gov/content/pkg/BILLS-119s6019enr/xhtml/BILLS-119s6019enr.html), §§ 202, 203, 302 and 303
29. [NIST Cybersecurity Framework](https://www.nist.gov/cyberframework)
