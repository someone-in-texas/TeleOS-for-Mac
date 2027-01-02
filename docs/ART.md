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

The game repository has the [artwork and sound credits](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/docs/ART.md), [landscape prompts](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/docs/landscapes.md) and [Blender source](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/scripts/comet-models.py). Both editions install the same [cover](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/main/cover.jpg) and runtime artwork. The offline package includes the license and notice.

The [Comet Run guide](COMET-RUN.md) and README use [5.1.0 game captures](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/tree/bdea7440bc73122929ba80ed659dadbc21ddc281/docs/images) for the canyon, city, four-pilot race, finish line, pilot files, Hangar, results and Flight Radio. The title, starting grid, ghost and other five worlds were captured from the same game revision at 1440 × 782 in headless Chromium using simulated controllers and a temporary pilot. Keep the [game media notice](https://github.com/someone-in-texas/Comet-Run-for-TeleOS/blob/bdea7440bc73122929ba80ed659dadbc21ddc281/NOTICE) with these images.

The [Gallery](images/gallery.jpg) and [Neon Glow](images/photo-filters.jpg) views use the Mac Gallery and its image filters with a temporary album, sample dates and a test host. The four-pilot race and Midnight Fjord images come from 1920 × 1080 gameplay of that same 5.1.0 revision. The album also contains the finish, gardens, title and [Home](images/home.jpg) screenshots.

The [Updates screenshot](images/updates.jpg) uses the Mac SwiftUI menu and Home badge in a hidden test window over the [Home screenshot](images/home.jpg). A simulated manual check finds an update for Sky Lab. All dates and package details are examples.

## Illustration prompts

These paintings and covers were made with the built-in image generation tool. The prompts below document art direction and requested sizes. The shipped paintings are 1672 × 941. The covers are square and larger than a tile on a 4K TV.

### [Home sky](../Resources/Twilight.png)

Use case: stylized-concept. Asset type: 4K landscape screen wallpaper for an original premium game console. 3840x2160, wide 16:9, full bleed artwork only. A tranquil cinematic night sky above a sea of clouds. Deep rich dark inky indigo, ultramarine and midnight blue sky across the entire top and left 65%, subtle fine twinkling stars with lots of negative space. The single focal point is a large luminous pearl crescent of a mysterious blue-violet PLANET in the RIGHTMOST quarter at x=82% y=39% (diameter 31% of screen height). Delicate thin luminous orbital rings of cyan and periwinkle stardust wrap around the planet on a diagonal, trailing off frame to the upper right, like an elegant drawn arc. Its shadowed face just barely visible. Very soft flowing translucent aurora ribbons in turquoise and violet drift horizontally near horizon, casting a glow. At the lower right beneath it billowy dreamy clouds tinted with lilac, lavender and pale cyan light, gently falling away into the distance toward the LEFT. Overlapping deep navy shadowed cloud silhouettes fading to dark at the bottom. Beautifully art-directed, refined painterly Japanese animated film background, atmospheric depth, silky clean gradients, dreamy and ethereal. Quiet, minimal, clean. Keep the top left and center dark calm blue. No foreground objects, people, buildings, land or vegetation. NO text, NO logos, NO UI, no panels, no icons, no frame. Full image edge to edge.

### [Lantern Isles](../Examples/LanternIsles/cartridge.xml)

The sample embeds the Lantern Isles JPEG cover in the XML. It demonstrates shipping a game tile in a manifest without requiring a second image file. The example contains no playable build or private repository link.
