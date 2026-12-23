# WardrobeSort

A **Windower 4** addon that gives each of your jobs its own bag, with a window drawn in the game's own
art. Tell it which jobs you want to
focus (say DRG, WAR, RUN, BST) and which bag each job gets (Wardrobe 1, 2, 3, 4). It works out
which of your gear belongs to each job, from your **GearSwap file** if you have one or from the
game's own job list if you don't. Then it moves every piece into its job's bag, one at a time,
through your inventory. Every character has its own setup, in its own file.

## Install

1. Copy the `WardrobeSort` folder into `Windower4/addons/` (keep its `libs` folder: the window's
   plugin is in it).
2. In game: `//lua load WardrobeSort`.
3. Type `//wsort setup` and answer the questions. (`//wsort` on its own lists every command.)

## The window

The window is drawn with **[NUI](https://github.com/jintawk/nui)**, in the game's own art: a real FFXI
window frame in the window style you picked in the game's config (it follows when you change it), the
game's menu font, item icons straight from the game's item data, and the game's gauges. It's drawn by
the game's renderer in the same frame as the rest of the UI, so it looks like part of the client, not
an overlay.

```
┌ WardrobeSort ──────────────────────────────── idle  x ┐
  For       Bag          Gear  Here  Move  Over   Used
  DRG       Wardrobe 1     14     6     8     -  62/80
  WAR       Wardrobe 2      9     3     6     -  62/80
  RUN       Wardrobe 3      9     2     7     -  65/80
  BST       Wardrobe 4      7     1     6     -  67/80
  weapons   Wardrobe 5      7     0     7     -   4/80

  Inv      46/80   Satchel  38/80   Sack     44/80
  ▬▬▬▬▬▬▬▬▬▬▬▬▬▬   ▬▬▬▬▬▬▬▬▬▬▬▬▬▬   ▬▬▬▬▬▬▬▬▬▬▬▬▬▬     (each bag has a fill gauge)
  ...
  Mode auto   Evict off
  Ready: 34 pieces to move
  [Plan] [Go] [Stop] [Refresh] [Setup] [Export]
└───────────────────────────────────────────────────────┘
```

| Part | Shows |
| --- | --- |
| Title bar | `WardrobeSort`, the state (`idle`, `SETUP` while it's asking you questions, `MOVING` while moving), and **x** to hide the window (`//wsort show` brings it back) |
| A row per bag | Who it's for (jobs, a rule like `weapons`, or `shared`), how many of their pieces you own (**Gear**), how many are already in it (**Here**), how many still need to go in (**Move**), how many are in its overflow bags (**Over**), and how full the bag is (**Used**). Green: nothing left to move. Red `-N`: the bag is N slots short. Amber **Used**: the bag is full |
| Bags | **Every bag you have**, always, with used / max and a **fill gauge** under each: green, **amber** with 5 or fewer slots free, **red** when full. Grey text: a Mog House bag while you're out, or an ignored bag (marked `*`). Locked wardrobes aren't listed. `//wsort ui bags off` hides it |
| Mode line | The mode, whether keepinv is on, and where evicted items go |
| Can't move | Pieces that are equipped, or in Mog House storage while you're out |
| Red lines | What will stop gear moving, and the fix: `Free 2 inventory slots (have 1)`, `Wardrobe 2 3 short: evict, or overflow`... |
| Status | `Ready: N pieces to move`, or `Every piece is in its bag.` While moving: `Moving 12 / 33` with a **progress gauge**, `Now:` the piece being moved **with its icon**, and the last 5 pieces put away, each with its icon, newest in green. After a run: what it put away, what's left, and those last 5 |
| Setup | While answering the setup questions, the question and what to type (including the GearSwap files it found) |

**Buttons** along the bottom light up under the mouse: **Plan** (every move, in chat), **Go**, **Stop**,
**Refresh**, **Setup** (the setup questions), **Export** (the CSV export, see **Export to CSV**). Go is
greyed out while moving, and Stop while not. Clicks on the window stay with the window; clicks
anywhere else go to the game as usual.

**Moving it:** drag it by the title bar. The spot is saved for that character. `//wsort ui lock` stops
dragging. Works with any **UI Scale** set in the launcher: mouse positions are converted to the game
window's pixels, so buttons line up at UI Scale 2 too.

The window updates after every command and every piece moved, and every 5 seconds otherwise, so gear you
move by hand shows up too.

### When NUI can't run: the plain text window

If the plugin can't load or NUI can't start (another tool already hooks the game's renderer, say), the
addon uses the plain text window from earlier versions instead. Everything works the same there; it's
just drawn as Windower text. Chat says why once, and `//wsort ui status` shows it any time. Right after
the game starts, NUI may have to wait a moment for the game's renderer; the plain text window shows in
the meantime and the NUI window replaces it as soon as it can.

![The plain text window, loaded](docs/preview-loaded.png)

![The plain text window, moving items](docs/preview-moving.png)

| Command | Does |
| --- | --- |
| `show` / `hide` / `toggle` (or `ui`) | Show / hide the window |
| `ui status` | Which window is in use, and NUI's own status line (worth pasting if something looks wrong) |
| `ui engine auto` | The NUI window when it can start, else plain text (default) |
| `ui engine texts` | Always the plain text window |
| `ui bags on\|off` | The bag panel (default on) |
| `ui lock` / `ui unlock` | Stop / allow dragging |
| `ui pos <x> <y>` / `ui reset` | Move it / put it back at 300, 300 |
| `ui size <n>` / `ui font <name>` / `ui alpha <0-255>` | Plain text window only: text size (10), font (Consolas, monospaced so the columns line up), background opacity (200). The NUI window always uses the game's own font and window style |

## Setup: four questions

```
//wsort setup
```

1. **Your bags.** Chat lists every bag: how full it is, which wardrobes you've unlocked, and
   which bags only open in your Mog House. Then it asks which jobs you want to sort.
2. **Jobs.** `//wsort DRG WAR RUN BST`
3. **A bag for each job.** It asks one job at a time and suggests the next unused wardrobe in
   order. `//wsort ok` takes the suggestion, `//wsort ok all` takes it for every job left, or
   name a bag: `//wsort w3`, `//wsort satchel`. For the example above, `ok all` gives
   DRG → Wardrobe 1, WAR → Wardrobe 2, RUN → Wardrobe 3, BST → Wardrobe 4.
4. **Is this the right GearSwap file?** For each job it shows the GearSwap files it found, and how many
   of the pieces they name you own, and asks:

   ```
   Step 3/4: is this DRG's GearSwap gear? (1 of 4)
      1. Valdimar/Valdimar_DRG.lua
      2. Valdimar/Valdimar_DRG_Gear.lua
      Together they name 46 pieces DRG can wear; you have 41 of them.
   ```

   `//wsort yes` uses them all, `//wsort 2` only file 2 (`//wsort 1 2` for several), `//wsort no` uses
   every piece the job can wear instead, or name the right file: `//wsort Valdimar_DRG_Sets.lua`. When it
   finds no file, `//wsort yes` uses every piece the job can wear. Your answers are saved;
   `//wsort files` asks again. In `jobs` mode this question is skipped.

It saves your answers and shows the **plan**:

```
Plan for DRG, WAR, RUN, BST
   DRG > Wardrobe 1: 41 pieces, 28 there, 13 to move
   WAR > Wardrobe 2: 36 pieces, 30 there, 6 to move  - 2 slots short
   RUN > Wardrobe 3: 52 pieces, 0 there, 52 to move
   BST > Wardrobe 4: 24 pieces, 19 there, 5 to move
   DRG gear from GearSwap: Valdimar_DRG.lua
   ...
   1 piece can't move: equipped
```

`//wsort plan full` lists every piece and where it goes (`//wsort plan DRG` for one job).
When it looks right, `//wsort go`. `//wsort stop` stops at any point.

You can skip the questions: `//wsort DRG WAR RUN BST` goes straight to the bag questions, and
`//wsort assign DRG w1` sets one job's bag.

## How it picks each job's gear

| Mode | Gear for a job is | Command |
| --- | --- | --- |
| `auto` (default) | what that job's GearSwap file uses if there is one, else everything that job can wear | `//wsort mode auto` |
| `gearswap` | only what that job's GearSwap file uses (no file = nothing moved for that job) | `//wsort mode gearswap` |
| `jobs` | everything you own that the job can wear, from the game's item data | `//wsort mode jobs` |

**GearSwap files.** It looks in your character folder (`addons/GearSwap/data/Valdimar/`) and in
`addons/GearSwap/data/` for every file for that job: `Valdimar_DRG.lua`, `Valdimar_DRG_Gear.lua`,
`Valdimar-DRG-Sets.lua`, `DRG.lua`, `DRG_Gear.lua`... (your name, then the job, then anything after a `_`
or `-`). It always asks you to confirm them first (setup step 4); `//wsort go` asks too for any job you
haven't confirmed yet. It reads every
quoted name in the file and keeps the ones that are real gear **the job can wear**, so a WAR-only
ring named in your DRG file is left out. Commented-out lines (`--` and `--[[ ]]`) are ignored, and
augmented pieces (`{name="...", augments={...}}`) count. To set a job's files yourself:
`//wsort file DRG Valdimar_DRG_Gear.lua` (several: `A.lua+B.lua`; `none` = every piece the job can wear;
`clear` = search again next time). If you keep sets in a shared file that your job file pulls in with
`include('...')`, `//wsort includes on` reads those too (only files in GearSwap's `data` folder).

**Augmented gear in an items file.** If you keep augmented pieces in one file as variables, and your
job files use the variables:

```lua
-- Valdimar-items.lua
gear.Brig_STRSTP = {name="Brigantia's Mantle", augments={'STR+20','Accuracy+20 Attack+20','"Store TP"+10'}}
gear.Valo = {}
gear.Valo.Head_WSD = {name="Valorous Mask", augments={'Weapon skill damage +5%'}}

-- Valdimar_DRG_Gear.lua
sets.engaged = {back=gear.Brig_STRSTP}
sets.ws = {head=gear.Valo.Head_WSD}
```

the addon reads the items file to learn which item each variable holds, then gives each piece to the jobs
whose files **use that variable**. So the Valorous Mask above goes to DRG's bag only, even though WAR
and BST can wear Valorous too. The items file itself never counts as any job's gear list, even when a job
file `include()`s it (so `includes on` is safe with it).

- It finds `<YourName>-items.lua` / `_items.lua` (or `-augments.lua`) in your character folder or the
  `data` folder by itself. Another name: `//wsort itemsfile Valdimar_Augs.lua`; `//wsort itemsfile off`
  turns it off; `//wsort itemsfile` shows which file it uses and how many gear variables it found.
- Works with `gear.X = {...}`, `gear['X'] = {...}`, nested tables (`gear.Ambu.DRG.STP`), and plain
  strings (`gear.Lance = "Trishula"`). A job file that uses a whole table (`gear.Ambu.DRG`) gets
  everything in it.
- Two pieces with the same name but different augments (two Brigantia's Mantles) both go to that job.
- `//wsort check Brigantia's Mantle` shows which variable it was found through.
- If you added the items file to a job's files earlier (`//wsort file DRG ...+Valdimar-items.lua`), it's
  now only used for its variables, so you can leave it or take it out.

**Job-list mode** finds a lot more: every piece the job can wear, even if no set uses it. Gear that
**every** job can wear (some rings, capes, Warp items) is left where it is, since it doesn't belong to one job.
`//wsort alljobs on` sorts it too.

**Gear more than one of your jobs uses** (Moonlight Ring, Sakpata's on DRG and WAR...): if it's
already in the bag of one of the jobs that uses it, it stays there. Otherwise it goes to the first job
in your list. Or give it a bag of its own: `//wsort shared w5`. The plan says how many pieces this
applies to.

## Rules: other bags for some gear

Rules send some gear somewhere other than its job's bag. For example, every weapon your jobs use
into Wardrobe 5:

```
//wsort rule weapons w5
```

| Rule | Moves |
| --- | --- |
| `rule weapons w5` | Weapons any of your focus jobs use → Wardrobe 5 |
| `rule DRG ammo satchel` | Only DRG's ammo → Satchel (WAR's ammo still goes to WAR's bag) |
| `rule all weapons w5` | **Every** weapon you own, used by your jobs or not (a BLM staff too) |
| `rule item Warp Ring w5` | One item, by name, wherever it is |

**Gear types:** `weapons` (main, off-hand and ranged weapons), `main`, `sub` (off-hand: weapons, shields,
grips), `shields`, `ranged`, `ammo`, `head`, `body`, `hands`, `legs`, `feet`, `neck`, `waist`, `ears`,
`rings`, `back`, `armor` (head to feet), `accessories` (neck, waist, ears, rings, back).

**Which rule wins:** an item rule first, then a rule for one job, then rules for all your jobs, then the
shared bag, then the job's own bag. Between rules of the same kind, the one added first wins
(`//wsort rule` lists them in order). Adding a rule for the same gear again changes its bag.

- `//wsort rule` lists your rules, `//wsort rule help` shows the examples.
- `//wsort rule remove 2` (its number in the list) or `//wsort rule remove DRG ammo`; `//wsort rule clear`.
- A rule's bag shows in the plan and the window as its own row (`weapons > Wardrobe 5`), and counts as a
  job bag: evict clears out of it anything it isn't meant to hold, and it can't be an evict bag.
- `//wsort check <item>` says when a rule is what's sending a piece somewhere.

## Overflow: extras into another bag

When a bag can't hold everything meant for it, send the extras somewhere else:

```
//wsort overflow w1 w7          DRG's Wardrobe 1 is full: extras go to Wardrobe 7
//wsort overflow w1 w7 satchel  ...then the Satchel once Wardrobe 7 is full too
//wsort overflow all satchel    every job / rule bag without its own overflow uses the Satchel
```

- The bag fills first; only what doesn't fit goes to its overflow bags, in the order you list them.
- Pieces **already sitting in an overflow bag stay there**, so a full Wardrobe 1 doesn't make gear shuffle
  back and forth between runs. When room opens up in Wardrobe 1 later, the next `//wsort go` moves them back.
- The plan shows `DRG > Wardrobe 1: 92 pieces, 78 there, 2 to move, 12 in overflow (Wardrobe 7)`, and the
  window has an **Over** column. `//wsort plan full` marks those moves `(DRG, overflow for Wardrobe 1)`,
  `//wsort bag w7` lists what it holds for which bag, and `//wsort check <item>` says when a piece is in
  overflow.
- `//wsort overflow` lists them; `//wsort overflow w1 off` removes one; `//wsort overflow off` removes all.
- Works for job bags, rule bags and the shared bag. The inventory can't be an overflow bag.
- Overflow bags aren't job bags: evict doesn't clear them out. If a "short" message says the bag is full of gear
  none of your jobs use, evict is the better fix; overflow is for when everything in it belongs there.

## One bag in detail

When a bag says it's short (`Wardrobe 5 7 short`), `//wsort bag w5` shows why:

```
Wardrobe 5: 78 / 80 (2 free)  -  for weapons
   Staying, belongs here (61): ...
   Leaving (2): Lost Ring > Mog Satchel (evict) ...
   Not used by any of your jobs or rules (15): BLM Staff, Lost Ring, ...
     //wsort evict satchel (or another bag) would move these out.
   Coming in (11): DRG Lance from Mog Satchel (weapons), ...
   Room: 2 free + 2 leaving = 4, for 11 coming in: 7 slots short.
```

Each piece says which job or rule it belongs to, and pieces that can't move say why (equipped, Mog
House only...). Works for any bag (`//wsort bag satchel`), not just job bags.

## Ignoring a bag

`//wsort ignorebag sack` (or `//wsort ignore bag sack`) leaves that bag alone: nothing is taken out of it
and nothing is put into it, even gear one of your jobs uses. Run it again to stop ignoring the bag;
`//wsort ignorebag` lists ignored bags, `//wsort ignorebag off` clears them. The inventory can't be ignored,
since every move goes through it (see `keepinv` below).

**Your inventory** can't be ignored, but `//wsort keepinv on` leaves whatever is **already in it** where
it is: gear you're carrying stays put, even if it belongs in a job's bag. The inventory is still used as the
stopover for every move, and pieces the addon pulls in itself (including ones parked there while two full
wardrobes trade) still go on to their bag. `//wsort keepinv off` sorts the inventory again. The window's
inventory line says `kept` while it's on.

If a job, rule, evict list or the shared bag points at a bag you ignore, it tells you, and gear meant for it
stays where it is (the plan shows `Wardrobe 5 is ignored`) until you point that somewhere else. Ignored
bags are listed in the plan and the window, and the window shows `ignored` in their row.

## Moving

- Gear is moved **one piece at a time**, through your inventory (the game can't move straight from
  one wardrobe to another), with a short pause between moves (`//wsort delay 0.6`). Each move waits
  until the game shows it done before the next one starts.
- **Free 2 inventory slots before you start.** Wardrobes can't pass gear straight to each other, so
  every piece goes through your inventory. When two full wardrobes need to trade (WAR gear in Wardrobe 1,
  DRG gear in Wardrobe 2), it parks one piece in your inventory, fills the slot that opens with a
  piece from the other wardrobe, and so on. That takes 2 free slots; with only 1 it can move gear into
  bags that have room, but not trade between full ones. The plan and the window say so when you're short.
- **Equipped gear isn't moved.** Swap it off, then `//wsort go` again.
- **Mog Safe, Safe 2, Storage and Locker** only open in your Mog House. Gear in them shows in the plan
  as "Mog House only"; run `//wsort go` from your Mog House to bring it out.
- **A bag that's too full**: the plan shows `- N slots short`. Free some room, or have it move
  everything else out of the job bags: `//wsort evict satchel` moves anything in a job's bag that none
  of your focus jobs use into your Satchel. Evict is off by default.
- **Several evict bags:** `//wsort evict satchel sack case` fills the Satchel first, then the Sack, then
  the Case. `//wsort evict add w8` / `//wsort evict remove sack` change the list, `//wsort evict off`
  turns it off, `//wsort evict` shows it. The plan says how many items go to each (`Mog Satchel 8, Mog
  Sack 4`), and warns when all of them together are short on room. A job's bag (or a rule's or the
  shared bag) can't be an evict bag.
- Zoning stops a move. Run `//wsort go` again; it carries on from where things are now.
- `//wsort ignore Warp Ring` never moves that item (run it again to stop ignoring it).
- **A piece didn't move?** `//wsort check Sakpata's Helm` says which of your jobs can wear it, which use it,
  where it should go, and what's stopping it: not in that job's GearSwap file, shared by two jobs and
  already in one of their bags, the bag it's going to is full, your inventory is full, it's equipped...
  At the end of a run, chat also lists how many pieces are left and why.

## Commands

`//wsort` or `//wardrobesort`.

| Command | Does |
| --- | --- |
| *(nothing)* / `help` | Every command, grouped (and a reminder to run `setup` if this character has no jobs yet) |
| `setup` | The setup questions (also the window's **Setup** button) |
| `DRG WAR RUN BST` / `jobs DRG WAR ...` | Pick the jobs, then a bag for each |
| `bags` | Every bag: used / max, free slots, which wardrobes are unlocked |
| `assign <job> <bag>` / `remove <job>` | Set one job's bag / drop a job |
| `plan` / `plan full` / `plan <job>` | What would move |
| `check <item>` | Where a piece goes, and why it isn't moving |
| `go` / `stop` | Move / stop |
| `mode auto\|gearswap\|jobs` | Where each job's gear list comes from |
| `files` | Check each job's GearSwap files again (yes / no for each) |
| `file <job> <file.lua>[+<file2.lua>]\|none\|clear` | Set a job's GearSwap files |
| `shared <bag>\|off` | A bag for gear several of your jobs use |
| `evict <bag> [<bag>...]` / `evict add\|remove <bag>` / `evict off` | Move everything else out of the job bags, filling these bags in order |
| `overflow <bag> <bag> [<bag>...]` / `overflow all <bag>...` / `overflow [<bag>] off` | Where a full bag's extras go (see **Overflow**) |
| `rule [<job>\|all] <gear type> <bag>` / `rule item <name> <bag>` | Another bag for some gear (see **Rules**) |
| `rule` / `rule remove <n\|name>` / `rule clear` | List / remove rules |
| `ignore <item>` | Never move this item (again to undo; alone to list) |
| `keepinv on\|off` | Leave what's already in your inventory where it is |
| `ignorebag <bag>` / `ignorebag off` | Leave a whole bag alone: nothing in or out (again to undo; alone to list) |
| `bag <bag>` | One bag in detail: staying, leaving, unused, coming in, and whether it fits |
| `includes on\|off` | Also read GearSwap `include()` files |
| `itemsfile [<file>\|auto\|off]` | Your augmented-gear variables file (see **Augmented gear in an items file**) |
| `alljobs on\|off` | Job-list mode: also sort gear every job can wear |
| `delay <seconds>` | Pause between moves (0.3 minimum) |
| `status` | Current settings and where each job's gear list comes from |
| `show` / `hide` / `toggle` | The window (see **The window**) |
| `ui status` / `ui engine auto\|texts` | Which window is in use / NUI window or plain text (see **The window**) |
| `ui bags\|lock\|unlock\|pos\|reset` (and `size\|font\|alpha` for the plain text window) | Window look and position |
| `export [<bag>...]` (or `csv`) | Every item in your bags (or just these) to a CSV file (see **Export to CSV**) |
| `cancel` | Leave the setup questions |
| `reload` (or `r`) | Reload the addon, like `//lua reload WardrobeSort`: stops any move, re-reads this character's settings file and GearSwap files |

**Bag names:** `w1`-`w8` (or `1`-`8`, `wardrobe 3`), `inventory`, `satchel`, `sack`, `case`,
and in the Mog House `safe`, `safe2`, `storage`, `locker`.

## Export to CSV

```
//wsort export                 every bag
//wsort export w1 w2 satchel   just these bags
```

Writes `addons/WardrobeSort/data/exports/<Name>_<date>_<time>.csv`, one row per item, which opens in
Excel, Google Sheets or anything else. The window's **Export** button does the same as `//wsort export`.

| Column | What |
| --- | --- |
| Character, Bag, Slot | Whose, where, and which slot of that bag |
| Item ID, Item, Full name | The game's item id, its short name (`Tot. Trousers +3`) and full name (`Totemic Trousers +3`) |
| Count, Stack | How many in that slot, and how many fit in a stack |
| Type | `Armor`, `Weapon`, `Usable`, `General`... |
| Equips to, Level, Jobs that can equip | For gear: the slot(s) (`Head`, `Ring`, `Main/Sub`...), its level, and the jobs that can wear it (`All jobs` when every job can) |
| Used by (your jobs) | Which of this character's focus jobs use it, from the same lists sorting uses (GearSwap files or job lists) |
| WardrobeSort puts it in | The bag sorting would put it in (blank when nothing would move it; `(ignored bag)` for a bag you ignore) |
| Status | `Equipped`, `In bazaar`... |
| Augments | The piece's augments, read with Windower's `extdata` library (blank if it can't read them) |

- Every bag is included, ignored ones too (exporting changes nothing).
- **Mog Safe, Safe 2, Storage and Locker** list what the game last loaded for them. For an up-to-date
  copy, export from your Mog House; chat reminds you when you're outside it.
- Names with commas or quotes are quoted the standard CSV way, so columns never shift.

## Each character has its own setup

Everything is saved **per character**, in its own file: `addons/WardrobeSort/data/Valdimar.xml`,
`data/Anajinn.xml`, and so on. Log in on Valdimar and the addon only knows Valdimar's jobs, bags, rules
and GearSwap files, and only moves Valdimar's items; log in on Anajinn and it's her setup and her bags.

- `//wsort setup` on a character starts the setup questions for that character.
- Switching characters starts clean: any setup questions or move in progress on the last character are
  dropped, and the window moves to where that character keeps it.
- GearSwap files are looked up for the character you're on (`GearSwap/data/Anajinn/Anajinn_WHM_Gear.lua`,
  `Anajinn-items.lua`...).
- Two characters logged in at once (two Windowers) each read and write only their own file, so they can't
  overwrite each other's settings.
- **Updating from 1.8 or older:** settings used to live in one shared `data/settings.xml`. The first time
  each character logs in, their settings are moved into their own file (chat says so). The old file isn't
  used after that; delete it once all your characters have logged in.
- `//wsort status` shows which file the current character uses.

Everything is set from the commands, but you can edit a character's file and `//wsort reload`:

```xml
<settings>
    <global>
        <jobs>DRG,WAR,RUN,BST</jobs>
        <assign>DRG=wardrobe,WAR=wardrobe2,RUN=wardrobe3,BST=wardrobe4</assign>
        <mode>auto</mode>
        <files>DRG=Valdimar_DRG_Gear.lua,WAR=Valdimar_WAR.lua+Valdimar_WAR_Gear.lua,RUN=none</files>
        <items_file>auto</items_file>
        <rules>weapons=wardrobe5;DRG:ammo=satchel;item:warp ring=wardrobe5</rules>
        <overflow>wardrobe=wardrobe7+satchel;all=satchel</overflow>
        <evict>satchel,sack</evict>
        <shared></shared>
        <ignore>Warp Ring,Dim. Ring (Holla)</ignore>
        <ignore_bags>sack</ignore_bags>
        <keep_inventory>true</keep_inventory>
        <ui>
            <visible>true</visible>
            <x>300</x>
            <y>300</y>
            <size>10</size>
            <font>Consolas</font>
            <alpha>200</alpha>
            <locked>false</locked>
            <bags>true</bags>
            <engine>auto</engine>
        </ui>
    </global>
</settings>
```

## Nexus

WardrobeSort carries `nexus_client.lua`, so [Nexus](https://github.com/Valdimar/Nexus) manages its window
like your other nui addons (GearGrid, Attainment, GearLens...):

- **Draw order:** where WardrobeSort's window overlaps another nui window, Nexus decides which is on top
  (the lower one, so its title shows; the one under the mouse after a moment), instead of load order.
- **Nexus's panel** lists WardrobeSort with **Show / Hide**, **Lock / Unlock** (they run `//wsort show`,
  `hide`, `ui lock`, `ui unlock`), its pin, and **Reload / Unload / Load**. `//nx hide wardrobesort`,
  `//nx top wardrobesort` and the rest work too.
- **Docking:** WardrobeSort's window is in the list Nexus shares with addons that dock, so a docking addon
  (Ailment) can snap to it.

Nothing to set up: load Nexus (in any order) and WardrobeSort registers within a couple of seconds.
`//wsort status` says whether Nexus is managing the window. Without Nexus loaded it sends nothing at all.
Only the NUI window takes part: the plain text window isn't drawn by nui, so Nexus doesn't see it.

`nexus_client.lua` is Nexus's own file (1.1, protocol 1), copied unchanged; when Nexus ships a newer one,
copy it over this one.

## The NUI plugin

The NUI window comes from `libs/_wardrobesort.dll`, a small 32-bit DLL with the NUI library built into it.
Nothing else to install: NUI is compiled into each addon that uses it, and addons that use NUI share
one hook into the game's renderer and one texture cache, so they don't fight over it.

To rebuild it (only needed to update NUI or change the plugin), with MinGW-w64 for 32-bit Windows:

```sh
sh plugin/build.sh                       # -> libs/_wardrobesort.dll
NUI_GXX=/path/to/i686-w64-mingw32-g++ sh plugin/build.sh
```

The game locks a loaded DLL: `//lua unload WardrobeSort` before copying a new one over. The NUI source is
vendored in `plugin/nui/` (NUI 1.3.1). To keep it in step with other NUI addons using NUI's own
`sync.py`, add `addons/WardrobeSort/plugin/nui` to its `consumers.txt`.

## Good to know

- Don't change gear (or let GearSwap swap) while it's moving; a piece that's equipped halfway
  through is skipped.
- It moves whole stacks (ammo included). Every copy of a piece goes to the same bag, augmented or not.
- `//wsort plan` changes nothing, so it's always safe to check first.

## Credits

WardrobeSort 1.14 by Valdimar @ Phoenix.

The window is drawn with [NUI](https://github.com/jintawk/nui) by jintawk (BSD 3-Clause License; the
license is in `plugin/nui/LICENSE`), which includes `stb_image.h` (public domain / MIT). Final Fantasy XI
is a trademark of Square Enix; neither WardrobeSort nor NUI is affiliated with Square Enix.
