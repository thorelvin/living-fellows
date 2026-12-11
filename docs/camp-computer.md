<!-- SPDX-License-Identifier: MIT -->

# The camp computer: EMMA

For illustrated player instructions, see [EMMA and camp computers in the Field Guide](https://thorelvin.github.io/living-fellows/#emma).

Every desktop computer in Knox Country still has EMMA on it: the Emergency
Management Assistant, an unfinished civil defense program the state installed
shortly before there was no state. She answers plain English at a full-screen
terminal. She is calm, precise and not especially kind about it.

EMMA makes no real internet connections and uses no hosted LLM or outside
service. She is a small offline parser with short-term context, and every
current-world fact she gives you comes from the save. References to county
networks and computer systems are fiction within the game.

**Enable EMMA** is on by default under **Sandbox Options > Living Fellows**.
Turn it off to hide computer and maintenance actions, computer recovery, and
EMMA's walkie-talkie grid report. Computer records are kept for when you turn
EMMA back on. While it is off, a drawer held by a locked computer opens like
ordinary furniture. Companion radio orders work with either setting.

## What is implemented

EMMA remains the Kentucky civil-defence beta installed on county machines in
1993, running on the fictional Larchfield Business Machines' LARCH/OS. Her
voice is bright, helpful and coldly matter-of-fact about a dead county. The
dialogue is original, with a dark edge inspired by GLaDOS rather than copied
lines. The operating system and the assistant are distinct.

- **Entirely offline.** No real internet requests, hosted LLM, external
  credentials or model downloads. Fictional county networks and computer
  services are allowed as part of the setting. Plain-English intents, synonyms,
  typo correction, names from game data and short-term context create the assistant effect.
  Answers use live save facts, concise lists and useful next steps. Unknown
  records get a clear explanation and suggestions for supported questions.
- **Questions and reference files.** Slang, common typos and ordinary statements
  have broader replies. Ask two read-only questions together, follow an item
  count with "is that enough for 300?", or ask about the subject of her last reply.
  Equipment, people, relationships, jobs, expeditions, radio and building controls
  have contextual follow-ups. Actions still need separate, checked
  confirmations. Twenty-six paged survival references cover water, wounds,
  medicine, food, power, vehicles and shelter. These explain standard game
  mechanics; they do not diagnose the player or override sandbox settings.
- **Care and privacy.** Distress and grief get gentle replies, including on
  locked EMMA and the persona machines. Jokes and automatic remarks pause during
  care, without advancing the lock or story. A white support notice appears once
  per session. When she is unsure what you meant, she asks once, directly, and
  understands everyday answers such as "yeah", "kind of" or "nah, I'm fine".
  Survival questions about dying in the game keep their normal answers. A sad or
  troubled message she cannot place gets a warm reply instead of a joke.
  A check-in on a later visit stores only a character timestamp.
  Options > Mods > Living Fellows includes **Record misunderstood EMMA messages
  locally**, enabled by default. At most 600 missed inputs are retained in
  `Zomboid/mod_storage/livingfellows/emma_missed_a.txt` and `emma_missed_b.txt`.
  Care conversations, saved notes and operator-name changes are excluded;
  nothing is uploaded. Turning the option off stops new recording.
- **Presentation.** A centred, full-screen display uses large code text and an
  opaque background. Text scales with the viewport: 28-pixel font height at
  720p, 40 at 1080p and 80 at 4K, without changing the game's font settings.
  Menu spacing tightens when needed to keep all five home shortcuts visible.
  Narrow views switch between menu and chat rather than squeezing both in.
  Question-dependent thinking steps take roughly 0.5 to
  2.5 seconds, followed by streamed text. Power, returning-operator greetings,
  session counts and requested notes support continuity. Low cached generator
  fuel can affect presentation without inventing a power failure.
- **Local access.** Computer detection uses the native Computer property,
  supporting all facings and modded objects with the same tags. The right-click
  entry requires a powered, nearby computer. EMMA works on computers anywhere;
  camp records, including people and expeditions, require the computer inside
  camp. Portable state follows the game's furniture pickup/placement payload.
- **Security.** About 40% of newly discovered outside-camp computers are
  locked. A lock covers the whole machine and stays with it when moved.
  Already-used EMMA computers retain access. The word puzzle gives exact
  position matches; hidden bracket groups remove a wrong candidate or restore
  attempts. Electrical skill helps and a successful hack awards a small,
  one-time amount of Electrical XP. Failure imposes one game hour of lockout;
  the same puzzle returns with fresh attempts afterward. Reopening or
  reloading never rerolls a puzzle or restores a spent bracket.
  Most computers wait for a password. A very few just wait.
- **Personal files.** Every computer has an assigned previous owner and
  short, original July 1993 entries matched to its room or building. Stories
  stay mostly grounded, with occasional dry humour. The owner and files remain
  fixed when the computer is revisited or moved.
- **System menu.** A numbered menu sits beside chat: camp report, the named
  owner's personal files, county and EMMA files, and log off. Both clicking and typing work. Ordinary
  text continues to EMMA, with history and context preserved.
- **A fresh start.** Ask `factory reset` or `reset this computer to factory
  settings`. EMMA asks for Y/N confirmation before erasing that computer's
  previous owner's files, firm branding, local history and unimported old notes. It
  restarts with EMMA branding and an empty personal directory. Mounted radio
  and battery parts, screen colour, access protections and connected equipment
  settings stay intact. Shared notes, fragments and operator recognition remain.
  Unlock a protected computer before asking. County and EMMA reference files stay installed.

## Following up

You can ask a short second question without repeating the whole subject:

| First question | Follow-up |
| --- | --- |
| How do I use a generator? | What fuel does it use? Then: Where can I get it? |
| Who is hurt? | What does she need? Or: Who is best at that? |
| How do I recruit someone? | What can I give them? How do I increase their trust? |
| What is everyone doing? | Why are they blocked? |
| Expedition status | What tools do they need? How is it going? |
| How do I mount a radio? | How far does it reach? How can I scan with it? |
| How do I control a building? | How can I discover its devices? |

EMMA follows the most recent subject. Name another subject to switch; if a
pronoun could mean several things, she asks which one. Current readings are
looked up again, and unavailable readings are not copied from an earlier reply.
An instruction such as "How do I refuel it?" explains the steps; `refuel generator`
uses the normal confirmation. Conversation subjects stay local to this computer's
short session and are not saved as permanent memories.

## One EMMA across computers

Ordinary EMMA computers share an explicit notebook and recognize your character
across desks. The shared record belongs to the world, so it survives character
death. A new character has their own name and conversation; the county's notes
and recovered computers remain. The notebook is shared information, not a private
diary. Care conversations are excluded.

Each ordinary computer contributes one fragment when EMMA actually boots.
Locked machines contribute after unlocking; SPIFFY, ELLIS and DUTY never
contribute. Moving, reopening or factory-resetting a computer does not count it
again. Ask `fragments` for progress: "Computer recovery: 1 fragment recovered."
Memory tiers arrive at 2, 4, 7, 12, 18 and 25 fragments; language understanding
works fully from the first visit.

The notebook holds 8 notes initially, 12 after two computers, 16 after four and
20 after twelve. Existing computer notes migrate once without rewriting their
old record. If there is no room, the remaining old notes stay on that computer;
free space and reopen it to finish importing them.

Ask `forget everything` to see which notes can be erased. `Forget note 2` proposes
that specific note; `forget all notes` proposes the whole shared notebook.
Both require a fresh Y/N confirmation and refuse if the notebook changes.
`Forget that conversation` clears only this desk's recent thread.

Medical and county-calendar indexes unlock their corresponding readings. A clinic,
pharmacy or research computer recovers the medical index; a police, emergency,
security, military, government or media computer recovers the calendar. Twelve
ordinary fragments recover either index still missing.

## Your condition and the county calendar

With the medical index, ask `how am I?`, `am I infected?`, `am I hungry?` or
`check my health`. EMMA reads your own native condition, including wounds,
bandages and needs. She gives the most urgent warnings first. Ordinary wound
infection, false-infection symptoms and Knox infection remain separate.
These readings are available outside camp too; they do not open camp records.

The first ordinary login after a confirmed Knox infection gives one warning,
without a countdown. `How long do I have?` requests a single approximate
estimate using the character's actual infection timing and mortality rule.
Missing timing or nonlethal mortality does not produce an invented deadline.
Care mode suppresses automatic notices, jokes and countdowns; explicit health
questions still receive plain readings. Moving or resetting the computer does
not repeat the infection warning.

Your operator file does not require a medical index. Try `my kills`, `days
survived`, `what are my skills?`, `where am I?` or `what do you know about me?`.
It reads your character, not the selected companion.

With the calendar index, ask `when is the helicopter?`, `when will the water
stop?`, `when will the power go out?` or `what is on the calendar?`. Dates come
from the current world's actual schedules. A possible helicopter window is not
reported as proof of a helicopter overhead. Never settings, past shutoffs and
an LF-restored grid have separate replies.

Ask `weather tomorrow`, `forecast in 3 days` or `next storm`. EMMA reads today
and up to six days ahead, including snow, fog and freezing temperatures. Missing
forecast records are reported as unknown. `When is dawn?` and `when does it get
dark?` use the seasonal almanac and work before the calendar index is recovered.

Follow-ups include `how long?` after a power date, `is it here yet?` after the
helicopter schedule, `what temperature?` after a forecast, and `what should I do?`
after a health report. Each reads again; old health and weather values are not
kept as permanent notes. Nothing polls your body or the forecast while the
computer is closed.

## Jump-start an unpowered computer

Stand beside it with Electrical 2, a screwdriver and an intact car battery
containing at least 5% charge. **Computer maintenance > Jump-start computer**
starts the native connection action. Successful connection consumes exactly
5% charge and opens the terminal for up to ten real minutes, ending early when
you close it. The battery remains your item; early logoff gives no refund.

Borrowed power supports EMMA and local password entry. It cannot run the radio,
building controls, camp-action requests or background password recovery. A
successful unlocked EMMA boot still contributes its fragment. The temporary
supply does not survive reloading and runs no background service.

## LARCH/WAVE radio desk

Mount a usable two-way walkie-talkie through **Local services > Computer
upgrades**. This requires Electrical 2, a screwdriver, one wire and two
electronics scrap. Then choose **Local services > LARCH/WAVE radio desk** or
ask `open radio`.

The radio uses the mounted handset's actual channel, tuning range and presets.
Choose a preset, use Left/Right in menu mode, or ask `listen to Weather` if
that preset exists. `Tune to 94.0 MHz` is a frequency example, not a promised
broadcast. Speaker volume and microphone mute are separate controls. Bars,
waveform and reception indicators follow real incoming activity and match the
screen colour; they are an animated activity display rather than audio
frequency measurements.

Ask `scan for broadcasts` to scan saved presets or choose **Band sweep** for
0.2 MHz steps within the handset's range. Each position gets a three-second
listening window; band sweeps stop after at most 5,000 positions. Reception
holds the channel. Choose **Continue scanning**, **Stay on this channel**, or
type `save this channel as Weather`. Silence does not prove that a station
never broadcasts. A single handset listens to one channel at a time.

An active expedition selects the team channel when Radio Desk opens. Scanning
while that mission is active requires Y/N confirmation because calls can be
missed. Stop/restore, leaving Radio Desk, closing the terminal, saving and
furniture pickup restore the pre-scan channel when the same handset still
owns that tuning. An external retune is respected; a changed mission ends the
scan. **Team / Marcus** provides report, recall and taxi shortcuts through
the existing station confirmation and native radio checks.

`What did we hear?` opens the notebook. It keeps the last 48 received text
snippets, up to 360 characters each, with frequency and game time. Recordings
are marked separately. **Heard stations** lists only frequencies actually
received by this PC. Select an entry by number; use PgUp/PgDn or the mouse
wheel to read long entries. Tab switches between commands and the numbered
controls; Esc goes back. The last expedition report is saved here only after
this station acknowledges it. Factory reset clears this radio notebook and
report; the physical handset and its native presets remain intact.

The implementation stages are:

1. **Core and computer system:** persona, small talk, camp status, people,
   storage and jobs; LARCH/OS menus, password recovery, portable notes and
   personal files. Keep the existing headless phrasing table, typo/context
   checks and fixed-world answer tests, and add security and persistence tests.
2. **Confirmed actions and richer records:** checked medic/refuel requests
   through the same validated command paths as the existing menus, with an
   explicit Y/N confirmation and fresh validation when accepted. Expand wounds,
   skills, job suitability, shortages, alarms, radio reports, debriefs and
   pending-delivery answers. Never execute arbitrary text as code or commands.
3. **Lore and downtime:** 648 original entries across 162 owners, plus 150
   archived county and EMMA files. Companions can take a short break reading
   local files at an accessible camp computer.

World-data reads stay bounded and occur on a question or explicit command,
not every frame. UI animation runs through the existing window update; cheap
power/proximity checks protect an open session. Automated checks and completed
in-game scenarios are recorded separately.

The core, confirmed requests and expanded lore are implemented. The current alarm record covers the active
alarm and the last cleared alarm in this session; it is not a permanent log.
Companion computer use during downtime is included in 0.26.71.
Native hardware movement and full save/reload are recorded in the
[computer-controls validation](validation-computer-controls.md). Hacking XP
still needs its separate native acceptance pass.

## LARCH/GRID: restore the power

Ask EMMA about **substations**, **restore power**, **grid heat** or the
**shutoff date**. Open **Local services → LARCH/GRID power control** for the
status page. The menu is available on ordinary computers; remote operations
need power and a mounted two-way radio.
When both radio and grid programs are available, **More services** holds
Computer upgrades and Expedition station so every shortcut stays visible.

Bring a spare computer with its radio mounted, a generator and fuel to a
substation. Place the computer within 40 tiles, power it from the generator,
then choose **Connect to grid**. The confirmation explains that this computer
and its mounted hardware stay permanently. Setup takes 30 game minutes.
The permanent placement starts when you confirm, so pickup and radio changes
are refused during setup as well. If that computer is destroyed before setup
finishes, the site and its slot free up and a replacement starts over.
A computer inside a camp keeps its usual screen and menu even within 40 tiles
of a substation. To connect one, choose **Connect this computer** on its
LARCH/GRID page; it then works like any other connected machine.
Once connected, that particular computer runs from the substation controller
even with the generator stopped. Other nearby equipment receives no free
power. You can take the generator home.

From a powered radio-equipped **base computer**, choose the linked substation
and start its controller crack. Every substation needs its own crack: five
game days below Electrical 4, four days at Electrical 4–7, or three days at
Electrical 8 and above. The best living resident of the active camp can supply
the skill. Duration is fixed when that crack starts.

**Cracking does no background work.** EMMA calculates elapsed time when you
use a computer or query her. With an equipped, powered two-way walkie-talkie,
choose **EMMA: Grid report**. A powered, unlocked radio-equipped base computer
must answer on the same channel within the native two-way range. The report
refreshes work and returns through real radio reception.

The time since your last look only counts if the cracking computer still has
power when you next look, so a generator that runs dry costs you that stretch.
Completed work always remains. A machine outside the loaded area earns nothing
until you are back near it; if it still has power then, the whole absence
counts. Moving the cracking computer pauses it, and ordinary companions leave
that machine alone. If the computer is gone, the site list shows
**Interrupted**: choose the site from another camp computer and EMMA resumes
from the saved checkpoint. Factory reset keeps installed hardware and grid work
intact.

An online controller permits temporary grid power. Starting adds 5% heat.
From cold, the grid runs for 24 game hours, or 48 with Electrical 8. The page
shows remaining time and heat; you can switch off early and cool sooner.
At 100% heat the breaker trips and stays locked until cold. A full cooling
cycle takes seven game days with one online site. Each additional online
site reduces that by one day, down to three days at five sites.

EMMA warns at 75% and 90% heat and reports a breaker trip wherever you are.
Anything you missed is read out at the next computer you use, along with
crack milestones and other grid news.

The native grid powers buildings, appliances and street lighting. Its native
shutoff calculation also affects unloaded fridge ageing, so food found during
a power window can be fresher. Water remains separate. Worlds configured so
electricity never shuts off retain that setting and hide grid control.

## More to ask EMMA

The reference archive is grouped into EMMA, county records, the Knox Event,
towns and landmarks, radio and television, local life, station help and
Outbreak fragments. Use
the numbered choices and More files; short views use First files to cycle
back. Late incident reports appear only when the save's calendar reaches
their date. Moving a computer keeps its previous owner's files and identity.

Try `Tell me about West Point`, `What is KnoxTalk?`, `What caused the outbreak?`,
`What is Dog Goblin?` or `How do I mount a radio?`. Follow with `tell me more`
for a related available file. These are stored reference summaries, not new
radio receptions. Asking whether a distant town is safe does not turn a count
of nearby zombies into a survey of that town. The infection's origin remains
unknown; theories are identified as theories.

EMMA also has more replies about fear, grief, boredom, friendship, trust,
privacy, food, confirmation and life before the emergency. Try `Keep me
company`, `Can I trust you?`, `You misunderstood`, `Do you drink coffee?` or
`Tell me something hopeful`. She has extra jokes, poems and short stories.
Further topics include dreams, music, screen colours, hobbies, birthdays,
sarcasm, apologies and being remembered. Try `Do you dream?`, `Was that
sarcasm?` or `Give me some good news`. Requests to sing still use her original
song replies. The reference directory also covers Irvington, Brandenburg,
Ekron, Echo Creek and more local businesses.
Inventory questions still use camp records: `Spiffo burger?` or `How many
Spiffo burgers do we have?` asks for actual supplies, not mascot history.

**Outbreak fragments** collects thirty-four darker accounts: contradictory records,
abandoned meetings, a basement telephone and an empty bus. Try `Tell me about
the blue carbon copy` or `Tell me about the empty bus`, then `tell me more`.
They are unverified local notes, unlocked by their July dates. Another sixteen
previous owners have darker four-entry stories on individual computers:
small crimes, institutional evasions and things their writers cannot quite
explain. These are original fictional accounts, with ambiguity left intact.

Twelve more staff stories connect the local businesses and services to their
own files: a care-home transfer list, a guest house's second register, a repair
shop's borrowed car and missing farm deliveries. Try `Tell me about Golden
Sunset`, `What about A-1 Hay?` or `Tell me about the second guest register`.
Complete business names remain distinct from a companion with the same first
name. Existing computers keep the owner already saved on them.

Further files cover the Art Gallery of Louisville, Home Sweet Gnome, Circuital
Healing, Irvington Speedway, Sunset Pines and Roxy's Roller Rink. The Speedway
has separate race-office and gate-security accounts. Try `Tell me about July
mittens`, `The fourth switch` or `Parking bay six` for more outbreak fragments.

## Branding coverage research

A read-only audit of the installed 42.21.0 stock map on 2026-10-26 found
3,536 placed desktop-computer sprites across 222 cells. It read 4,065 map
headers and the relevant lot packs, using the four desktop sprites identified
by the native tile definitions. Matching against room rectangles, including
buildings anchored in neighbouring cells, resolved 3,532 computers to 99 room
labels. Four placements at the map's northern edge had no matching room.
These are stock-map placements, not counts from a running save or random
furniture generation; they exclude challenge maps and modded maps.

The largest direct room label is `office` with 2,411 computers. Other useful
coverage includes 150 in police/detective offices, 240 in home room types,
132 in education room types, 82 in medical room types, and 57 in `laboratory`
or `lab`. Public `library` rooms add another 15 beyond the education total.
These groups describe rooms, not the distribution of named companies.

The game's `media/textures/printMedia/logos/` folder contains 184 PNG files.
Some are variants, duplicates or artwork fragments, so that is not a count
of distinct organisations. The catalogue retains the useful marks, redirects
duplicate names and replaces photos with their firm's emblem. Examples:

| Coverage | Existing original artwork |
| --- | --- |
| Research | `FinneganResearchGroup.png` |
| Health | `MedicalCentre.png`, `FamilyDentistry.png`, `OptimaEyes.png` |
| Education | `LouisvilleStateUniversity.png` |
| Broadcast and news | `LBMWNetwork.png`, `KnoxTalkRadio.png`, `ENewsNowNetwork.png`, `TheKentuckyHerald.png`, `AmeriglobeCommunications.png` |
| Banking and office services | `SkyBlueBanking.png`, `ValuInsurance.png`, `MindPeaceInsurance.png`, `HomewardRealEstate.png`, `SpeedyLegal.png` |
| Industrial and transport | `MassGenfacCo.png`, `UnitedShippingLogistics.png`, `KYTransit.png` |
| Electronics and retail | `Valutech.png`, `ElectronHouse.png`, `Spiffos.png`, `HitVids.png`, `WormOfBooks.png` |
| Fuel | `Fossoil.png` |
| Car sales | `nolanLogo.png`, `ScenicMileCarDealership.png` |
| Hotels and motels | `HavishamHotelSuites.png`, `EconoRoom.png`, `SleepEazzzeInn.png` |

The expanded catalogue provides 212 distinct terminal identities: 196 named
marks and 16 camp or sector emblems. New artwork includes Sunstar, U-Store It,
Lectromax, Pizza Whirled, Greene's, the Rusty Rifle, GigaMart and Jackie Jaye.
Food service, retail, hotels and electronics now have their own fallbacks.
McCoy, Knox Bank and several awkward sign-panel logos have transparent
terminal adaptations. GigaMart and Jackie Jaye are original terminal artwork
for verified room identities; they are not claimed as reproductions of stock
shop signs. Prompts and references are recorded in
`docs/terminal-art-manifest.json` and `docs/terminal-expanded-art-manifest.json`.
Six further terminal adaptations cover Twiggy's, West Point DIY, The Wizard's
Keep, Taco del Pancho, Muldraugh Police and Rosewood Fire. Their original
flyers guide the identities; transparent, brighter lettering fits the CRT
glass. Purple stays a rare screen colour even on the purple-and-gold
Wizard's Keep mark. Prompts, source hashes and alpha bounds are recorded in
`docs/terminal-community-art-manifest.json`.
The next six headers cover Meade County Police, West Point Town Hall,
Hobbs & Perkins Hardware, Ovo Farms, Lenny's Car Repair and Ekron Community
College. The Riverside police flyer names Meade County Police, so that name
is retained. The college and town-hall marks are original terminal adaptations
of the verified names and printed identities.
Six further headers add Al's Auto Shop, Stuart & Log, Darkwallow Lake Guest
House, A-1 Hay, Guns Unlimited and Golden Sunset Nursing Home. All twelve now
have matching original staff stories. Golden Sunset uses care-home files;
Darkwallow uses guest-house files. Aqua pairs with the blue repair and guest
house marks, sand with hay and the nursing home, and green with Guns Unlimited.
The rare-purple draw still takes priority. Every header has transparent
margins so the CRT glass shows through; the manifest records the selected
generated PNG without pixel processing.

Brand selection follows these rules:

- Prefer a verified shop/unit or organisation match from a curated location
  or an unambiguous original sign associated with that unit. A room called
  `office`, a nearby sign across the street, or a brand elsewhere in the same
  mall is insufficient evidence. Mixed or unknown premises get a fallback.
- Use room type for the fallback and archive category. A lab is not
  automatically Finnegan, and a bank is not automatically Sky Blue.
- Keep the owner brand, the operating-system colour and EMMA's camp access
  separate. Preserve origin branding, files and lock state when furniture
  moves. A camp dashboard can display the camp emblem without changing the
  previous owner's identity.
- Inspect each original mark at thumbnail size. Preserve its aspect ratio;
  very long wordmarks and artwork with opaque backgrounds need special
  treatment. Keep each mark's recognisable colours, with common subdued CRT
  brightness, a gentle tube tint, scanlines and small phosphor corner marks.
  Fit without stretching and clip transparent source margins consistently.
  A scoped native UI shader removes suitable flat backing colours and makes
  dark ink readable. Purple uses matching monochrome phosphor. Source PNG
  pixels stay unchanged, and the shader releases its state after each draw.
- Resolve branding on first discovery or an explicit refresh, cache it and
  keep all sign/location searches bounded. Do not scan the world per frame.

Automatic assignment uses explicit branding, unambiguous native room labels,
40 curated native advert definitions and a bounded same-room sign search.
Conflicting tenants, generic offices and unknown businesses retain sector
emblems. A catalogue logo does not imply that every premises bearing that
name can be identified. No company is invented for an unknown building.

Owner stories cover more than two dozen contexts, including education,
research, news and broadcasting, retail, factories, transport, hospitality,
healthcare, farms and homes. Verified named firms prefer a matching archive;
newspaper brands use print-reporting stories rather than broadcast scripts.

Local research evidence is in `artifacts/emma/research/`:
`computer_logo_audit.py`, `computer-census.csv`,
`computer-census-summary.json` and `stock-logo-inventory.csv`. The parser was
checked against the installed JAR's `IsoMetaGrid` header loader, `IsoLot`
record reader and `IsoCell` tile lookup. The census itself did not launch a
game session; later native presentation checks are recorded separately.

## Using a computer

Stand near a desktop computer, right-click and choose **Use computer**. Your
character faces the screen and the terminal fills your player view. Its
content stays centred when the resolution changes. The computer needs power:
a generator in range, or grid power inside a building while the grid still
runs. The menu entry appears only for a powered, nearby computer.

The display sits inside an original 1993-style Larchfield monitor: beige ABS
plastic, side vents, a small power switch and green indicator at the left,
and brightness/contrast wheels at the right. Its straight lower bezel and
control layout were designed from scratch. A generated scanline-glass texture sits behind the live text, keeping
letters and the caret clear. The frame has a transparent screen opening and
scales in sections to preserve its corners and controls. The text stays large
and the content remains inside the glass at different resolutions. The two
skin assets are preloaded before first use.

Startup begins with an animated **Larchfield Business Machines BIOS** image.
It reveals across the glass in the computer's own phosphor colour, then runs
the memory count and hardware checks before starting EMMA. The complete
sequence takes about five seconds; **Enter** skips it. Missing artwork falls
back to text, and startup does not query the camp's people or stock records.

The computer plays its startup recording once when it boots, using the
game's sound volume. The recording can finish over the welcome screen.
Skipping boot, closing the terminal or losing power stops it immediately.

- **Enter** skips the BIOS image, memory test and hardware checks during boot.
- Press a displayed **number** to select an item while the menu is focused,
  or use **Up/Down** and **Enter**. Clicking also works.
- **Tab** or **Shift+Tab** switches between menu and chat, keeping your draft.
  Start typing a question to enter chat; numbers in chat are ordinary text.
- Type a question and press **Enter**. EMMA thinks for a moment, then types.
- **Enter** while she is still typing skips to the end of her reply.
- In chat, **Up** and **Down** recall earlier lines. **Page Up**, **Page Down** and the
  mouse wheel scroll through the text. Long replies open at their question and
  first answer. Scrolling back keeps your place while EMMA types, and resizing
  preserves the text you are reading. The footer shows which rows are visible.
- Type `clear` to wipe the screen. **Esc** returns from a file submenu to
  EMMA; at the main menu it logs off. Typing `exit` also logs off.

The terminal closes if you walk away. If the power fails, the screen shows the
failure and goes dark.

Each machine receives green, golden-sand or aquamarine text matched to its
brand's colours. Fossoil uses aquamarine; warm marks favour golden sand and
green marks favour green. Neutral marks keep a seeded choice. About one in a
hundred receives purple as a special exception. Existing machines receive
their brand pairing once, then keep it when moved or reloaded. This does not
change locks, puzzles or notes. Logos retain their recognisable brand hues
with the same CRT treatment as the rest of the screen; rare purple screens
use a monochrome purple rendition. A computer at
home shows the camp emblem while retaining its previous owner's files.

## LARCH/OS, passwords and personal files

The numbered system menu sits beside EMMA. Select **Camp report**, open the
previous owner's **Personal files**, browse **County files and EMMA**, or
**Log off** by clicking or typing the
number while the menu is focused. Ordinary text still goes to EMMA. Escape returns from the file menu;
from the main menu it closes the terminal.

About 40% of newly discovered computers outside camp require account recovery.
Computers you have already used with EMMA retain access. A locked computer
stays locked when carried home; moving it does not change its owner or files.

The screen names its recovery tool:

- **Words:** choose a six-letter candidate; feedback counts letters in the right
  positions. Bracket groups can remove a wrong word or restore attempts.
  **Every wrong word remembers** also recalls a sentence from the owner's files.
  Each character occupies a fixed-width cell. Hovering emphasizes the whole
  word or matching bracket group without shifting the neighbouring characters.
- **UNDELETE.EXE:** click an index word or type a search. Restore the four owner
  files, following each recovered index. Other owners' sectors are marked and
  do not count towards this computer's recovery.
- **Code wheel:** open the physical handbook beside the PC. Its last page has
  the wheel: turn the symbol to the requested outer letter and read the numbered
  window. Use arrows, the mouse wheel or the turn buttons. Keeping a handbook
  in your inventory reduces the next new wheel lock to one challenge. The
  [printable wheel](larchfield-code-wheel.svg) uses the same fixed mapping.
- **Talk to EMMA:** press 1-4 or click an argument. She checks factual claims,
  and remembers a caught lie when you return. Arguments do not repeat within
  an attempt; a failed discussion can be retried after one game hour.
- **LARCH/KEY:** find the owner's access card in another nearby drawer or beside
  the computer. Select **Swipe card**, or right-click a carried access card and
  choose **Swipe at the computer** while that reader page is open. The inventory
  option reads the exact card selected; the page command prefers a service card,
  then this owner's card. Compare the reader log with your swipe and fill the
  open stripe cells by clicking a candidate or typing digits. Spaces and dashes
  between typed digits are ignored. The five badge digits add up to the final
  two check digits. Correct digits stay verified; a digit outside the displayed
  candidates costs no attempt. Higher Electrical reduces gaps and decoys and
  increases the mismatch allowance. The reader supplies one older clean read
  after two mismatches, and a skilled nearby companion can read one gap.

One in five card readers has no owner card left nearby; its stored read still
provides a recovery path. An owner swipe normally leaves two gaps, while a
service swipe leaves one. Electrical 6 or higher removes one more gap, with at
least one remaining. Running out of mismatches locks the reader for one game
hour. Verified digits, hints and swipes survive; swiping during the lockout can
prepare the next attempt. Compact screens keep the stripe, check rule and digit
choices while dropping optional illustration and history.

After recovering a LARCH/KEY account, select **Encode service card** while
carrying that owner's card. It becomes reusable on later LARCH/KEY machines;
it does not bypass other recovery tools. A slipped hardware reset cannot encode
a service card because it erased the owner profile.

A few computers ask you to step away from the screen. Read their instructions;
the county's recovery systems have kept working longer than their operators.

Ask `what locks have I beaten?` for your Recovery Log. Solving each recovery
tool earns a named computer licence, displayed when a camp computer boots.
Cracking and hardware resets restore access but do not count as puzzle wins.
The licence is a title, with no stat bonus.
The card reader is the tenth recovery tool; an existing LICENSED operator keeps
the title when the new tool is added.

Higher Electrical training supplies a visible edge. An available companion
with higher Electrical can give one spoken hint without taking over the job.
The movement lamp is faster for a closing threat; Flash, Steady and Off are
available in mod options. Taking a hit closes the terminal.

Successful word recovery awards 15 base Electrical XP; the other everyday tools
award 30, and rare recovery awards up to 60, once per computer. Other ways in offers slow cracking or a physical
hardware reset with a screwdriver and Scrap Electronics. These pay a lower
tier; a slipped reset erases the old files and gives no XP.

If a desk is interlocked, recover the account and select **Unlock drawer**.
Supplies appear in that real storage when it is released. A crowbar can force
the drawer while the computer remains locked. Old-owner supply notes refer
only to items whose actual placement was verified.

Attempts, the latest feedback and any lockout timer stay above the scrolling
word board. It opens at the first candidates; **Page Up**, **Page Down** and
the wheel reach the remaining words, brackets and previous guesses.

Running out of attempts locks recovery for one game hour. Afterward, the same
words return with fresh attempts. Old feedback, removed candidates and used
bracket groups remain recorded. Closing, losing power or reloading does not
reroll the puzzle.

The file collection contains 648 original entries by 162 owners. Computers
receive a fixed owner appropriate to their room, building or verified firm.
These are dated July 1993 stories, separate from EMMA's current camp records.
The **County files and EMMA** menu adds 150 archived files about the assistant,
public notices, road reports, shelters and the county's last working days.
It works outside camp after unlocking the computer. Files are grouped into
small numbered pages; reading a long entry starts at its heading, and
Page Up/Page Down or the wheel scrolls through it. Existing computers keep
their original owner and files.

## What she can tell you

| Ask something like | She answers with |
| --- | --- |
| `status` | One camp report: people, work, food, power, weather and movement |
| `who is here`, `where is Kate` | Your recruited companions, what they are doing and where, by distance and compass direction from the terminal |
| `who is hurt`, `how is Kate` | Health, wounds and bandages, hunger, thirst, stress and spirits. Expedition members are reported as away |
| `who is best at first aid`, `skills` | Highest recorded relevant skills among the people currently at camp |
| `how many nails`, `any ammo left` | Counts across marked camp storage, with which containers hold them |
| `how much food` | Food items, total calories and roughly how many days they last for the people at camp |
| `what is everyone doing`, `any problems` | Work in progress, waiting and blocked, with blocked reasons |
| `power`, `weather`, `time` | Generator fuel and condition, outside temperature and sky, game date and day count |
| `any zombies` | Movement within 40 meters of the terminal, nearest distance and direction |
| `shortages`, `alarms` | Stock targets and incomplete audits; active camp alerts and the last cleared alert this session |
| `expedition`, `deliveries` | Observed or radio-reported progress, last debrief and returned cargo awaiting storage. Collected, carried and stored remain separate |
| `advice` | The most urgent thing she can see, in order: bleeding, low health, low generator fuel, a crowd outside, blocked work, low food, night |
| `remember the key is in the van` | Saves a note. `what did i tell you` reads notes back; `forget everything` erases them |

She tolerates typos and follows subjects through brief acknowledgements and
changes of topic. Try `where are they?` after asking about nails, `is that
enough for 250?`, then `how many more?`; each check reads the current stock.
`No, I meant screws` changes the item. A quantity is an operator-supplied
target, not an invented recipe requirement.

After a person report, try `how tired is she?`, `what is she good at?` or
`is she stressed?`. A single reported patient supplies a subject; groups and
duplicate names ask for a full name or a numbered choice typed in chat.
Actor references use LF identity, so another actor reusing a name cannot
silently replace the original. Distant-place follow-ups retain the archive's
uncertainty instead of substituting nearby zombie counts.

`What were we talking about?` lists recent questions. `Back to nails` or
`go back to the previous topic` restores a read-only subject. `Check again`
refreshes it; `tell me more` expands an operating note, follows related lore
or varies a conversational reply. Arithmetic supports `double it`, `minus 2`
and `divide it by 3` after a calculation, without evaluating input as code.

Temporary memory holds at most eight subjects and sixteen recent questions.
Subjects expire after 24 intervening turns; ten real minutes of inactivity,
a reversed clock or world teardown also clears the thread. Brief logoff and
reopen at the same PC retain it. This state contains no native objects,
cached camp measurements, executable requests or confirmation tickets, and
is not written into the save. Explicit notes remain separate and persistent.
`Forget that conversation` clears only the temporary thread.

There are 38 practical operating-help topics and 42 conversational subjects,
including home, silence, anger, guilt, hope, rest, art, books, honesty and
promises. `How do I label containers?`, `how can we gather wood?` and `how to
find broadcasts` accept ordinary instructional wording. Ambiguous or unknown
questions still get a limitation or request for a clearer subject. EMMA also
has more original jokes, short stories and poems. Nothing requires a real
internet connection or hosted model.

You can also ask EMMA to do a few practical things from a camp computer:

- `refuel generator` or `refuel <vehicle name>` queues the existing refuel job.
- `send medic to <name>` proposes an available companion with the highest
  First Aid skill who can currently reach and treat that person.
- `retry job <job ID>` retries one blocked job through the normal Retry path.
  EMMA includes the job ID and automatic retry countdown in blocked-work reports.

She names the target and asks `[Y/N]`. Type `y` or `yes`, then press Enter
to submit it; `n` or `no` cancels. Another question or menu selection cancels
the pending request too. Nothing happens before confirmation. Requests expire
after two real minutes and are discarded when the computer closes or loses
power. EMMA rechecks camp access, target identity and eligibility when you
accept. Treatment, supplies, safe routes and storage still follow the normal
game rules. An unlocatable cargo item is never counted as stored.

The camp emblem follows the computer's green, golden sand, aquamarine or
purple phosphor. Company marks use matching or complementary screen colours;
their shapes stay recognisable on all four backgrounds.

## Local building controls

Choose **Local services** from EMMA's numbered menu. A powered desktop can be
connected to its building with Electrical 2, a screwdriver, one electric wire
and two electronics scrap. An outdoor desktop can connect to a loaded building
within six tiles. Choose **Discover building** to survey its loaded floors.
Discovery runs at 64 tiles per real second with Electrical 0, rising to 128
with Electrical 10. Large buildings take longer. On a camp, levels above the
building's plan are checked quickly and stay hidden unless something answers
there. The radar shows equipment on
the selected floor; floor bars and the growing list show the actual survey.
Use numbers or click a row, PgUp/PgDn or the wheel to page, and **Floor** to
change the radar level. At large font sizes the list takes priority over the
radar. Tab switches to chat and Esc goes back.

**Equipment** opens saved records without starting a survey. You can open a
device during discovery and return with Back; discovery continues on the
computer's other pages. Closing pauses it. Choose **Resume discovery** after
reopening. **Abort scan** ends the pass and retains found records; the next
pass starts fresh. Saving retains discovered equipment, but a game reload
starts a fresh pass rather than restoring a partial cursor.

Fridges, televisions, radios, other computers and the building alarm are read-only
finds, shown separately from controllable equipment. There is room for 256
controls and another 256 read-only finds. Out-of-range tiles and record limits
are reported explicitly; discovery never loads distant parts of the map.
Completing a pass awards a small amount of Electrical XP once per building
panel. House details and discovered devices are cached. Discovery runs only
while the computer window is open; commands still recheck the selected physical
device.

Building security has its own password, shared by that building's computers.
Unlocking the computer or moving an unlocked one into a bank does not authorize
the building. Recover the building password, or use its matching physical key.
No new locks are added to map doors. Another mod's coded or padlocked doors are
left to that mod.

- **Doors and shutters:** unlock/lock existing key locks. Remotely opening an
  ordinary door needs a fitted motor; camp shutters need one too. Native grouped
  garage doors move together. People, bodies, vehicles, barricades and lost
  actuator power block movement. The computer's backup battery cannot power a
  door motor.
- **Lights:** switch native lights, or a constructed floodlight with its own
  usable fuel/battery. Ordinary camp lights need a fitted relay. On an equipment
  page, type `name Kitchen lights` to rename a device, or `group Perimeter` to
  assign a light to a named group. Switching an unchanged state does no redraw.
- **Generators:** start, stop, repair or queue the existing camp refuel job. An
  available companion walks to the generator and uses the stock action. Missing
  scrap, blocked access and interrupted work use the existing camp retry
  policy. Outside camp, start/stop/repair use an idle nearby recruited companion
  who is following, staying or guarding. Local requests retry after three game
  minutes. A new order cancels that local request.
  A fitted remote starter uses a real removable car battery; each start attempt
  consumes one percent of its charge. Fuel, connection, condition and native
  startup failures still apply.
- **Security:** arm/disarm the existing building alarm, silence this building's
  active alarm, or fit a speaker for a siren and evacuation announcement. Both
  speaker modes make real noise that attracts infected. Silence does not stop
  alarms in other buildings. Contacts, motion detections and supply changes are
  recorded in a history limited to 256 entries.

Relay/contact installation needs Electrical 3, a screwdriver, one wire and two
scrap. A motor needs Electrical 4, one wire and four scrap. Motion sensing adds
one actual motion sensor and needs Electrical 4. A siren/PA needs Electrical 3,
an amplifier, one wire and two scrap. A remote starter needs Electrical 4,
two wires, four scrap and a real car battery. Installation is a cancellable
physical action beside the selected device; components are checked at completion.

**Automatic routines are opt-in.** Night lighting switches the selected lights
at 20:00 and 06:00. Lockdown closes and locks the authorized openings, leaving
obstructed steps pending. Select a real loading shutter as the return garage
before enabling its return routine. It opens for an approaching expedition and
closes only after the crew is home, the returned car is stopped inside with its
engine off, and the doorway is clear. Roadside parking leaves closure pending.
Moving/disconnecting the authorizing computer suspends its routines.
Closing the computer pauses its sensors and scheduled routines and silences its
siren/PA. Reopen the computer to resume monitoring. Mounted radios keep listening
while the window is closed.

Controller cracks use saved timestamps rather than a background service.
Their progress is settled on contact with EMMA. Only an energized grid keeps
a small global breaker timer; idle grid control does no computer or world
surveying.

## Upgrade to an expedition station

Mount a real two-way walkie-talkie with Electrical 2, a screwdriver, one wire
and two scrap. The computer gains an antenna on its frame. Its native radio
keeps its identity, tuning and original battery; the PC powers the mounted
receiver without charging that original battery. Type `channel 88100` to tune
it, or use **Radio channel / status**. Expedition radios must be equipped,
working, tuned to the same channel and within their native transmission ranges.
A progress report requires an actual return transmission; unreachable crew do
not reveal fresh remote information.

From a camp station you can review and launch walking or driving wood, search,
scouting and fishing expeditions, select the crew/leader, request progress,
recall them and answer route-block decisions. Wood supports **Full load**, with
the existing 256-log ceiling. Reviewed crew and mission details are rechecked
before launch. The station can also book, inspect or cancel Marcus's taxi
through the same booking service as a handheld radio.

**Choose destination on map** opens the normal world map and preserves the
terminal session. Right-click a target, select it and return to mission review.
Known map targets allow 1,000 tiles walking or 5,000 driving; equipment and route
checks still apply. Turn-home choices include 12 and 24 game hours. See
[map-selected expeditions](map-expeditions.md) for knowledge and woodland rules.

An optional UPS needs Electrical 4, a screwdriver, one wire, four scrap and a
charged car battery. A full healthy battery supplies six game hours of active
PC/radio use; poor condition shortens that time. It supplies this computer only
and never changes the building's electricity. Remove it to recharge normally.
Radios, UPS batteries, locks, files and memory move with the native furniture
item. Their added weight counts. A native pickup break drops the exact mounted
parts; an uncertain native transfer is recorded for inspection and never replayed.
You can remove upgrades beside an unpowered PC through its context menu.

Mounted radio receivers use the existing one-second scheduler. Closed computers
do not search nearby squares or floors, or poll unused backup batteries. Native
load/place notifications restore mounted radios when their furniture appears.
While the computer is open, device discovery reads at most 16 loaded squares per
step and yields to the remaining frame budget. Its cached array is reused between
updates. Sensors share a separate 256-check budget and never load distant cells.

**LF circuits need no other mod.** Named lighting circuits operate the fitted
native relays; the generator-supply circuit queues the normal start/stop services.
Grid supply stays independent. Individual fridge/freezer isolation requires a
further native extension: this version does not simulate it by changing food
or inventory containers. Stopping the actual generator still removes its real
refrigeration supply normally.

## Companions at the computer

With safe routines enabled, a companion may use a powered, unlocked computer
in the same camp room during a quiet break. One person uses a machine at a
time. They walk to a genuine access position and spend about 18 seconds
reading local county or EMMA files. Illiterate companions choose another
activity. A successful visit records which file they read and has a ten-minute
cooldown; blocked access pauses attempts for two minutes.

Opening the computer takes priority over a companion's visit. Danger, a new
order, loss of power, removal of the machine or disabling routines also stops
it. Companions use the existing native hand-work pose rather than opening a
second terminal window. They do not unlock machines, submit requests, earn
hacking XP, change inventories or read and rewrite the player's private notes.

## Rules

- **Camp records stay at home.** Questions about people, storage, food, jobs
  and expeditions need the computer inside your marked camp. Outside it,
  EMMA still answers about local power, weather, time and movement, keeps
  your notes and offers small talk. Carry a computer home for camp access.
- **Bounded reads.** Every answer reads the world once, when you ask. Storage
  counting stops at 40 containers, 600 items each and 4,000 in total, and
  EMMA says when a count may be incomplete (for example, an unloaded
  container). The zombie count scans at most 2,000 entries.
- **Memory.** Each computer keeps its own small memory in the save: the name
  you gave with `call me ...`, up to eight notes of 80 characters, and when
  you last visited. Damaged or oversized memory is cleaned up or ignored on
  read.
- **Single-player keyboard player only**, like the rest of the mod.

## Verification

With a marked camp, a generator and a desktop computer:

1. Right-click a computer without a UPS with the generator off. **Use computer**
   should be absent. Turn the generator on, stand nearby and use it. The character
   faces the screen and the boot screen types out.
2. Ask `how many nails`, then `and screws?`, then `how many of them`. Compare
   the counts with the shelves.
3. Ask `who is hurt` and `how is <name>` for a companion. Wound a companion
   and ask again.
4. Ask `status`, `power`, `weather`, `time` and `any zombies`. Check the
   generator fuel against its own panel.
5. Type `call me <name>` and `remember <something>`, leave with `exit`, save
   and reload, and use the same computer. EMMA should greet you by name, say
   how long you were gone and read the note back with `what did i tell you`.
6. Use an unlocked computer outside camp. People, storage and expedition
   questions should explain the missing camp access; time and weather work.
7. Walk away mid-reply, and separately turn the generator off while the
   terminal is open. The first closes at once; the second shows
   `*** POWER FAILURE ***` before closing.

The `terminal` gameplay harness covers the intents, typo tolerance, context,
every answer against fixtures, memory normalization, fuzzed input and the live
world adapter against fake game objects. The UI tests cover the menu entry,
the walk-and-sit action, the boot screen, typing, history, clear, exit,
walking away, power loss and memory across sessions.

Also verify a word guess and bracket bonus, close and reopen to check the
board persists, exhaust the attempts and wait one game hour. Confirm the same
board returns and XP is awarded once when unlocked. Move a used computer
through furniture pickup and placement; its lock or unlock, owner files,
remembered name and notes should stay with it.
