# Licensing request: TimeSaver (draft, not sent)

**Status:** draft for the project owner to review and send. Nothing from TimeSaver is used
until a written reply grants permission. Record the reply (date, sender, exact scope) in
`research/sources.json` under `timesaver`, and change `use` to `"cite"` only if the grant covers it.

- **To:** the contact address listed on timesaver.gg (Firenova OU). Check the site's
  contact or legal page for the right address before sending.
- **From:** the project owner's own address. Fill this in yourself; it isn't stored in the repo.
- **Subject:** Permission request: WoW: Forever leveling gear data in a free addon (PocketBIS)

---

Hello TimeSaver team,

I maintain **PocketBIS**, a free, open-source addon for World of Warcraft: Forever
(https://github.com/PocketDr2026/PocketBIS). It shows a small panel next to the character
window with a recommended leveling item for each equipment slot, by class, specialization,
faction and level bracket, plus where to get the item.

Your leveling gear guides (for example
https://timesaver.gg/tools/wow-forever/leveling-gear/priest/shadow) are the most complete
resource of this kind for Forever. Section 8 of your Terms says TimeSaver content may not be
reused without permission, so I'm asking before using any of it.

**What we would like to do**

1. Use the item recommendations in your WoW: Forever leveling gear guides (item, slot,
   class/spec, level range and acquisition source) as a data source for PocketBIS.
2. Ship that data inside the addon, which is free and distributed through GitHub and addon sites.
3. Keep it current by re-checking your pages when Forever patches change items.

PocketBIS also has its own independently researched picks. Your recommendations would sit
alongside them and always be labeled as yours. We would never merge them into ours or present
them as ours. If it's easier for you, we can take the data as a file (for example a
spreadsheet with item, slot, class, spec, level range and source) instead of reading your pages.

**What we would commit to**

- Credit TimeSaver by name, with a link, in the addon's panel next to each recommendation
  sourced from you, and in the README.
- Use only the item-level facts listed above. No guide text, images, layout or branding.
- Never charge for the addon or put the data behind a paywall.
- Check every item against the game client before it is shown (PocketBIS already checks
  item IDs, required level, class and faction in game), and report errors we find back to you.
- Follow any conditions you set, such as scope, attribution wording or a review before release,
  and remove the data promptly if you ever withdraw permission.

**What we would like from you**

- Written permission (a reply to this email is enough) stating:
  - the scope: which guides, classes or level ranges;
  - whether we may ship the data inside the addon (not just link to you);
  - how we should keep it current (re-check your pages, or receive updates from you).
- Any attribution wording you prefer.
- If you would rather not grant this, a short "no" is also helpful, so we don't ask again.

Thank you for your work on TimeSaver.

Best regards,
[Name]
PocketBIS maintainer

---

## Before sending

- [ ] Confirm the contact address on timesaver.gg (it isn't recorded here).
- [ ] Fill in the sender name. Use your own email account; nothing personal goes into the repo.
- [ ] Optional: send similar requests to ForeverChanges (foreverchanges.pro, Waypoint Digital SL)
      and wowf.io. Their terms also forbid bulk reuse (see `research/sources.json`).

## After a reply

Record it in `research/sources.json` under `providers.timesaver.grant` (not under `sites`):

```json
"grant": {
  "date": "YYYY-MM-DD",
  "from": "name and role of the person who replied",
  "scope": "their exact wording of what may be used",
  "redistribute": true,
  "attribution": "their preferred credit line"
}
```

- `redistribute` is `true` only if the reply allows shipping the data inside the addon. If
  it is `false` or missing, the import is refused.
- Keep the reply itself outside the repo (it may contain personal addresses). The grant fields are enough.
- Import with `node tools/pbis-data.js import <file> --provider timesaver --dry-run` first, and
  only the scope the grant names. Imported picks still have to pass in-game `/pbis verify` like everything else.
- If they say no or withdraw permission later, set `"revoked": "YYYY-MM-DD"` in the grant. The
  build then fails until every TimeSaver item is removed from `research/curated/`.
- Leave `sites.timesaver.use` as `"forbidden"`. The grant allows citing TimeSaver pages only on
  the items TimeSaver supplied.
