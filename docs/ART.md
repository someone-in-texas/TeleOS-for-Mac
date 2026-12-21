# Artwork and sound

The app ships its assets. Building and playing it require no image or audio services.

## Native art and music

[The controller mark](../Resources/Mark.png) and [Dock icon](../Resources/TeleOS.icns) are original Core Graphics drawings. Re-render with `swift scripts/icon.swift` from the project root. The scene uses a static painting. [Starlight](../Sources/TeleOS/Home/Starlight.swift) adds twinkling points, light traveling on both ring arcs and faint pools of light on the rim, aurora and clouds. Their positions follow the trailing edge and aspect-fill crop of the painting. Core Animation runs these layers only on the open Home screen, with motion enabled in both TeleOS and macOS. Home typography, selection rings and controls scale independently at the display’s backing resolution.

[Night Window](../Resources/Audio/NightWindow.m4a) is an original 131.2-second stereo loop. Slowly detuned chords sit under sparse, panned bell notes. Delay tails wrap back to the first measure. The six menu sounds use the same synthesis. The 180 ms shutter adds two soft ticks and a rising glass interval after the PNG is saved. To regenerate the packaged audio with NumPy and Apple’s afconvert, run `uv run --no-project --with numpy --python 3.12 scripts/score.py`.

## TeleOS Game Gallery

The **Discover** compass uses the macOS `safari.fill` symbol. The [included Gallery](../Shops/Game%20Gallery/TeleOS-Shop.xml) pairs the TeleOS controller mark with a [ringed planet](../Shops/Game%20Gallery/assets/rings.webp) created with OpenAI image generation. [Core Animation](../Sources/TeleOS/Shops/ShopTheme.swift) moves highlights along the rings when motion is enabled. **Starlane** is an original 96-second instrumental. The [source score](https://github.com/someone-in-texas/TeleOS-Game-Gallery/blob/68b0440d763733f66d3e31f004d6ea4168243fb9/tools/score.py) layers light percussion with electric piano, chimes and bass.

The Gallery includes small fallback covers for Lantern Isles, Comet Run, Splitstone and Sustain. Four stills from Sustain show the station piano, the waiting area, the motel and the lake. The developer granted permission to include these images in the Gallery and its bundled preview. The other twelve screenshots load from the pinned game repositories on demand. See the [notice](../Shops/Game%20Gallery/NOTICE) for credits and media terms.

[Game night](images/game-night.jpg) is a Blender rendering of the Gallery on a TV. Two pearl-white concept controllers carry the illuminated rings, colored face buttons and star from the [website](https://teleos.games/) illustration into the room. The TV shows a real Game Gallery screenshot from a disposable TeleOS library. It illustrates software for existing controllers. The earlier overview remains labeled TeleOS 1.5.0.

## Orbit Arcade

The [example shop](../Shops/Orbit%20Arcade/TeleOS-Shop.xml) is available in the source checkout and TeleOS Checks app. It uses original drawings built from gradients, stars and orbital paths. The shop background, mark, game cover and fictional pad illustration were drawn locally in Canvas 2D. The two JPEGs show the start and finish of the actual [Orbit Relay puzzle](../Shops/Orbit%20Arcade/packages/Orbit%20Relay/site/index.html) in WebKit at 1440 × 810. The 12-second stereo [Moonglow](../Shops/Orbit%20Arcade/assets/moonglow.mp3) cue uses four synthesized chords, a bell melody and a short panned echo. No samples or remote assets are required.

## Comet Run studio

[The Blender scene generator](../scripts/comet-models.py) builds the fleet from hulls, canopies, beveled wings, engines and lacquered trim. Cycles traces the lighting on 25 yaw and roll poses per paint finish, seven Hangar views, three spinning meteor shapes with cool and molten surfaces, the crystals, rings and four power cells. The script projects the engine mounts using the same matrices as the hull. Those coordinates keep live exhaust attached during a turn.

The smoke sheet comes from 20 small Cycles volumes with turbulent density and colored scattering. A denoised black plate supplies the light, and FFmpeg converts it to straight alpha before WebP compression. The [flight renderer](../Cartridges/CometRun/site/flight-view.js) combines the baked artwork with live headlight beams, colored ground reflections, impact plumes and changing thrust. The [track projection](../Cartridges/CometRun/site/skyway.js) keeps the contact plane fixed through changes in slope, banking and field of view. All gameplay runs on Canvas 2D.

To rebuild the shipped sheets, use Blender 5.3, FFmpeg and libwebp’s `cwebp` on your path. Run `blender -b --factory-startup --python-exit-code 2 -P scripts/comet-models.py`. Append `-- --proof` for small previews or `-- --only magma` to rebuild just the night meteors. `-- --project` saves an editable contact sheet in `.build/comet-studio/`.

### Light on the Starfall Circuit

Comet Run 4.0.1 keeps the painted skies, cover, audio, objects and Hangar portraits. The title uses the display pose’s nozzle midpoint and exhaust axis to place the hoop. Its near rim crosses in front of both cyan trails, just as it does on the cover.

The racing model pitches about 13° farther toward the course than in 4.0. Rebuild the 25 banks for all ten finishes, their engine mounts and the material projections together with `blender -b --factory-startup --disable-autoexec --python-exit-code 2 -P scripts/comet-models.py -- --only banks`. Use `-- --only trim` for an edit confined to the material paths. The [trim file](../Cartridges/CometRun/site/fleet/trim.js) includes the display pose. [Fleet](../Cartridges/CometRun/site/fleet.js) projects each path once per pose and shares it between paints.

The [landmarks](../Cartridges/CometRun/site/landmarks.js) are original Canvas paths. The game paints and reuses the current world’s cut rock, ice, towers, leaves and orbit debris. It drops those plates at a sector change. Skyway samples the same saved travel distance for panels, light, rail joints and wing highlights. Its two night skies add a crescent over the basalt and a silver moon over the ice. The camera and the depth-one plane still come from the same projection for players and targets.

After the ship passes a fence or misses an object, the renderer moves it into the foreground by distance traveled. Fences cross at the gate plane. Rocks and pickups wait until their last possible contact. The ship remains visible through them, their shadows stay on the road and pilot numbers and scores stay on top. Once a row leaves the simulation, only the renderer retains it until it passes out of view. These extra frames never enter a checkpoint or change a collision.

The first draw of a large WebP sheet can stop a running frame while WebKit decodes it. The game starts preparing the pickup, debris, magma and vapor sheets as soon as the title loads. On browsers that support decoding to a bitmap, each bitmap replaces its image in the cache. A failed decode keeps the original image path and the drawn fallbacks. Launch and input never wait on that work.

Only the runtime geometry and game files travel in the cartridge. Keep proof renders, replay data and comparison recordings outside it. The [flight guide](COMET-RUN.md) uses captures from disposable flights.

The [flight radio](../Cartridges/CometRun/site/sound.js) mixes seven instrumental tracks and four sampled effects with live synthesis. The [local MP3s](../Cartridges/CometRun/site/audio/) were made with voice-agent and ElevenLabs Music and Sound Effects. The ignition burst, stone impact, flypast and finish beacon have no narration. A stereo panner follows ship position. The mixer keeps at most two decoded music tracks in its cache, fades between sectors and limits overlapping effects. The original sequencer follows the flight clock and doubles as a fallback. Crystal sounds climb with a streak. Choose **Music + FX**, **FX only** or **Off** from the title, radio or pause screen.

| World | Instrumental track |
| --- | --- |
| Sunset Canyon | Salt Flats Radio |
| Aurora Fjord | Glasswing |
| Voltage City | Night Market |
| Glow Gardens | Phototropism |
| Black Sun | Last Red Giant |
| Ember Gorge | Afterburners |
| Midnight Fjord | Under the Ice |

## Illustration prompts

These paintings and covers were made with the built-in image generation tool. The prompts below document art direction and requested sizes. The shipped paintings are 1672 × 941. The covers are square and larger than a tile on a 4K TV.

### [Home sky](../Resources/Twilight.png)

Use case: stylized-concept. Asset type: 4K landscape screen wallpaper for an original premium game console. 3840x2160, wide 16:9, full bleed artwork only. A tranquil cinematic night sky above a sea of clouds. Deep rich dark inky indigo, ultramarine and midnight blue sky across the entire top and left 65%, subtle fine twinkling stars with lots of negative space. The single focal point is a large luminous pearl crescent of a mysterious blue-violet PLANET in the RIGHTMOST quarter at x=82% y=39% (diameter 31% of screen height). Delicate thin luminous orbital rings of cyan and periwinkle stardust wrap around the planet on a diagonal, trailing off frame to the upper right, like an elegant drawn arc. Its shadowed face just barely visible. Very soft flowing translucent aurora ribbons in turquoise and violet drift horizontally near horizon, casting a glow. At the lower right beneath it billowy dreamy clouds tinted with lilac, lavender and pale cyan light, gently falling away into the distance toward the LEFT. Overlapping deep navy shadowed cloud silhouettes fading to dark at the bottom. Beautifully art-directed, refined painterly Japanese animated film background, atmospheric depth, silky clean gradients, dreamy and ethereal. Quiet, minimal, clean. Keep the top left and center dark calm blue. No foreground objects, people, buildings, land or vegetation. NO text, NO logos, NO UI, no panels, no icons, no frame. Full image edge to edge.

### [Lantern Isles](../Examples/LanternIsles/cartridge.xml)

The sample embeds the Lantern Isles JPEG cover in the XML. It demonstrates shipping a game tile in a manifest without requiring a second image file. The example contains no playable build or private repository link.

### [Comet Run](../Cartridges/CometRun/cover.jpg)

Use case: illustration-story. Square 1:1, 1536x1536, finished vivid key art for a premium indie arcade game cover. Full-bleed edge to edge square illustration, no outside border, no rounded corners. A small dynamic white and tangerine ORANGE delta-winged rocket racing diagonally up and to the right through an endless dusky COSMIC CANYON of purple asteroids. Rear three-quarter view. Bold beautiful clear silhouette in the upper-middle, with two glowing bright cyan engine trails curving back towards the lower left, passing through a floating golden ring. Strong perspective, the horizon has a dazzling gradient from a warm apricot orange glowing sun and coral pink sky over the horizon to deep plum and dark indigo shadows at bottom. A few sharp stars and orbiting golden diamonds. Polished stylized modern retro sci fi poster art, clean graphic shapes, deep atmospheric perspective, simple high contrast, iconic chunky forms, joyful speed. Include a large readable custom italic bold white sporty racing logotype near the bottom, centered and stacked on 2 lines, exactly "COMET" over "RUN" with RUN in golden yellow. Chic slanted angular letterforms with subtle extrusion, slight forward sweep, two short racing lines beside RUN. Cover logo occupies lower 40 percent. No other text. No branding, age rating, badges, or UI. No characters.

### [Canyon background](../Cartridges/CometRun/site/canyon.jpg)

Use case: stylized-concept. Image 1 is the cover for my local original game Comet Run. Make a wide 16:9 full-bleed landscape illustration for its in-game background. Use the same exact vivid polygonal color palette and art direction as the background on that cover, but show ONLY a landscape: sunset purple rocky canyon with dramatic cliffs on the far left and far right edges and violet mist receding into the distance. Central perspective looking straight down a wide valley toward a large glowing peach-orange setting sun near the top third at x=50% y=28%. Arching exposed rocks off to the sides. Rays of coral peach sunset and magenta violet sky. Strong atmospheric perspective, angular painterly faceted stylized game art. A clear bright opening at the center. The lower half must be quiet, dark and deep purple, clean mist in the middle with the canyon walls only at the far edges. It's a background plate for a 3D arcade game, so keep the middle and lower center open and simple. No text, no logo, no border, no HUD or UI, no rocket, no engine trails, no diamonds, no rings, no roads or track and no foreground floating asteroids. Only an extraordinarily beautiful landscape.

### Comet Run campaign

The built-in image generation tool made four new background paintings. Each prompt used this shared direction followed by the course description.

Use case: stylized-concept. Original video game background plate for Comet Run. Create a breathtaking single wide cinematic landscape illustration, horizontal 16:9 full bleed edge to edge. Bold angular faceted hand-painted forms like premium anime arcade racing concept art, saturated luminous atmospheric perspective. View looking straight ahead into a VAST empty space with a central vanishing point halfway across and 38% down. Frame on extreme left and right, detailed sky in upper third, receding haze. Critical negative space for moving gameplay: the LOWER HALF is quiet, simple deep midnight mist or dark water, low contrast, dark, soft, most of the center is empty. No text, logos, vehicles, road, foreground objects, racetrack, characters, stars as collectibles, UI, border or game props. Environment:

* [polar](../Cartridges/CometRun/site/polar.jpg) — Glacier fjord on a foreign moon. Giant luminous crystalline shards and angular ice bluffs framing the extreme side edges, dark royal blue shadows with frosted cyan edges. Overhead a beautiful sweeping band of green-turquoise aurora with hints of ultraviolet winds across an inky starry sky, under a slim high silvery white crescent. A far icy mountain range and blue fog at the horizon. Deep navy unbroken mist below. Gorgeous cold electric blue, ethereal, clean and dreamy.
* [neon](../Cartridges/CometRun/site/neon.jpg) — Aerial canyon BETWEEN two impossibly tall art-deco futuristic megacity districts in the clouds at night. Tiers of charcoal indigo towers lightly outlined in hot pink, laser-violet and electric blue neon at the far edges. Stylized dashes of glowing windows, no writing or signs. A huge hot pink and red luminous striped synthwave sun low on the horizon between the skylines. Warm coral horizon cloud line. Open air, purple-pink mist fills the gap and fades to plain navy in the lower half. Horizontal clouds and tiny twinkles. Iconic graphic shapes, mysterious and fast.
* [bloom](../Cartridges/CometRun/site/bloom.jpg) — Enchanted bioluminescent alien rainforest over a sweeping open sea of mist. Dark wildly curved arching ancient tree trunks draped in tendrils on BOTH FAR SIDES, sprays of glowing translucent aqua and electric lime leaves, a few glowing pink bell blossoms on their branches. Faraway floating islands with long thin waterfalls in a green jade haze. Bright mint sky opening at the horizon. Center dark peacock blue and teal fog fading into deep ink. A sense of soaring through the canopy at night. Magical and otherworldly.
* [eclipse](../Cartridges/CometRun/site/eclipse.jpg) — A black sun eclipse in a blazing golden halo with several luminous arcs in an ember red cosmic sky over a volcanic moon. Monumental pillars of floating obsidian, angular broken basalt cliffs with hair-thin streams of orange lava pouring off the extreme side edges, backlit against receding layers of bright crimson haze. Distant sparks. Deep, very dark warm plum burgundy fog below. Huge scale, cinematic drama and a sense of hurtling into the unknown.
