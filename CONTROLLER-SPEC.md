# TeleOS controller profiles

A controller type describes one family of pads. TeleOS uses the same mapping for the Home screen, Gallery, the button tester and every game. Each connected pad keeps its own player number, input state and release checks.

Start with [Arcade Stick](Examples/Controllers/Arcade%20Stick/Controller.xml) for a macOS extended gamepad or [Cloud Pad](Examples/Controllers/Cloud%20Pad/Controller.xml) for a device that sends a fixed HID input report. Both examples use fictional device names. Replace the identity and controls with values for your hardware.

## Quick start

1. Use the installed TeleOS app. Connect your controller and run the first command below. Find the vendor and category that macOS exposes, or the device identity for a raw HID gamepad or joystick. The same pad may appear in both lists.
2. Copy an example to a new folder named after the controller. Edit `Controller.xml`, give it a unique ID and set the layout. A single XML file is sufficient. You can keep documentation, test reports or helper code beside it.
3. Validate your copy with `--validate-controller`. For HID, pass a sample report as hexadecimal pairs with optional whitespace. A bad manifest, length or report ID exits with status 64. Validation works without a connected pad.
4. In windowed TeleOS, use the mouse or keyboard to choose **Controllers → Import Controller…** and choose **From GitHub** for a repository with a root `Controller.xml`, or **Choose Local** for a folder or file. For a project already in `MyControllers`, just refresh. The picker copies the validated manifest to `MyControllers/<name>/Controller.xml`. Existing files are never replaced.
5. Open **Controllers → Controller Types** to check the installed profile. Use **Test Buttons & Sticks** under a player to check the mapping. Let go of the controls after connecting. A press used to wake a pad is ignored until it returns to neutral.

```sh
console="$HOME/Applications/TeleOS.app/Contents/MacOS/TeleOS"
"$console" --list-controllers
"$console" --validate-controller 'Examples/Controllers/Arcade Stick'
"$console" --validate-controller 'Examples/Controllers/Cloud Pad/Controller.xml' \
  --report '01 00 08 08 80 80 80 80 00 00'
```

The last command should report neutral sticks and game buttons with `Home false · Capture true`. Replace `08` in the third byte with `00` to test release. The list command only reads controller identity fields. It omits serial numbers and sends no output reports.

![Controller Types lists the two built-in pads and the imported Cloud Pad profile](docs/images/controller-types.jpg)

## Where profiles live

```text
Controllers/
  Nintendo Switch Pro Controller/Controller.xml
  Wireless HORIPAD/Controller.xml
MyControllers/
  Arcade Stick/Controller.xml
```

TeleOS scans immediate, visible subfolders on startup, after import and when you select **Refresh Controller Types**. Use **Open MyControllers** to find your active directory. A local build uses the checkout. A portable build uses `~/Games/TeleOS/MyControllers`. Only the two built-in folders ship in the app. Git ignores personal profiles except the empty `.gitkeep` placeholder.

For live development, edit the installed copy, or put the entire profile folder directly in `MyControllers`. Refresh after editing, moving or removing a profile. Refresh can reconnect affected pads. **Review Skipped Profiles** reports invalid packages. Other valid controllers stay available.

A shared profile can include one optional `<repository>https://github.com/OWNER/REPO</repository>` child under `<controller>`. Publish `Controller.xml` at the repository root. TeleOS can then offer updates even if the owner sent you the XML directly. A Git checkout follows its own origin. Access to a private repository is optional. If it is unavailable, the local mapping remains usable.

TeleOS reads data from `Controller.xml`. It never executes package scripts, loads libraries or imports companion files. A new protocol requiring handshakes, variable packet formats or device output needs a native driver in TeleOS. Raw personal HID profiles accept input only.

## Schema 1

Use a regular UTF-8 file named `Controller.xml`, at most 64 KiB. Avoid symbolic links. The parser rejects DTDs, entity declarations, unexpected elements and unknown attributes. Names and values are case-sensitive. Integers accept decimal or `0x` hexadecimal notation.

All attributes below except `updatePolicy` are required on the root `<controller>`.

| Attribute | Meaning |
| --- | --- |
| `schema` | `1` |
| `id` | Stable, unique dotted ID, at most 96 characters. Use two or more segments. Each starts with a lowercase ASCII letter followed by lowercase letters, digits or hyphens. TeleOS reserves `teleos.` |
| `name` | Display and import folder name, up to 64 characters and 240 UTF-8 bytes. No leading dot, slash, backslash, colon or control characters |
| `version` | Text up to 24 characters |
| `updatePolicy` | Optional attribute. Use exactly `commit`, `version` or `release` |
| `driver` | `gamecontroller` or `hid` for a personal profile |
| `layout` | `standard` or `switch`. Games see this as `pad.switchLayout` |

### Update policy

For a new independent mapping, keep the `version` attribute and add `updatePolicy` to the same opening tag.

```xml
<controller schema="1" id="studio.pad" name="Studio Pad"
            version="1.4.0" updatePolicy="version" driver="gamecontroller" layout="standard">
  <match vendor="Studio Pad"/>
</controller>
```

Use `version` to keep README and log edits quiet until you publish a higher mapping version. `commit` alerts for every eligible source commit. `release` requires a stable, published GitHub release such as `v1.4.0` on the selected branch with a matching `Controller.xml`. Include the declaration in the tag. Use releases or distribute a pinned copy when a fresh install should avoid development work.

For `version` and `release`, use one to three numeric components with no leading zeroes, up to 24 characters in all. `1.0` equals `1.0.0`. `1.9` precedes `1.10`. SemVer prereleases sort below the corresponding stable version. Build metadata never raises precedence. Invalid required versions and unsupported policies fail validation.

Omitting the attribute keeps legacy text and checks. Clones follow their origin and branch. GitHub XML imports follow the reviewed commit history. Shared XML uses its repository and version. To adopt or change a policy, bump the version and distribute the change through the current channel. Publish a new tagged release if leaving `release`. The installation review shows the change before it takes effect. Older TeleOS versions that reject unknown attributes need a console update first. See [update rules](docs/UPDATES.md#package-update-policies).

### Listing a profile in a shop

A developer can publish a pinned mapping and let players decide whether to [approve controller installation](SHOP-SPEC.md#controller-installation). TeleOS copies only the validated XML. Installation approval does not authorize new drivers, extra access or future updates. A player can keep using an installed profile when a later mapping requires a newer TeleOS.

Add an optional `<minimumTeleOSVersion>2.0.0</minimumTeleOSVersion>` child directly inside `controller` when the mapping needs a [minimum console version](SHOP-SPEC.md#require-a-teleos-version). Use a plain numeric version. TeleOS keeps the listing visible and locks incompatible installations or updates. An existing mapping remains available.

Add one optional [`shopListing`](SHOP-SPEC.md#describe-an-item-in-its-package) child directly inside `controller`. A profile can include `developer` and `description` there along with an icon, captioned screenshots, recommended age, requirements and other details. The [Orbit Pad example](Shops/Orbit%20Arcade/packages/Orbit%20Pad/Controller.xml) uses a fictional vendor.

Keep the referenced images alongside `Controller.xml` or below its folder. The shop checks the images. XML-only import still works without them. A shop can [supply its own description, cover and screenshots](SHOP-SPEC.md#choose-a-shop-description-cover-and-screenshots) without adding those files to the installed profile. Listing text cannot change matching, the driver or access to hardware. Older readers that reject unfamiliar elements need an update before importing these profiles.

### Matching and priority

A `<match>` has exactly one of `vendor` or `category`. Each value is an exact match for `GCController.vendorName` or `GCController.productCategory`. Each rule is an alternative. Prefer the most specific vendor match. Many unrelated controllers share a category.

The catalog loads bundled profiles first, then personal folders in name order. The first valid profile keeps its ID, HID identity and match rules. An import with a collision is rejected. A device can advertise both joystick and gamepad usage, so changing only the usage still counts as a collision. Within each group, vendor matches take priority over category matches. An unmatched extended gamepad keeps the standard macOS input path.

If an HID device is also visible to GameController, add a `<match>` for that macOS identity. This lets TeleOS count the direct endpoints and keep only the extra macOS controllers. Without a matching rule the same pad could occupy two seats. If direct HID is unavailable, the macOS fallback uses standard GameController inputs with the profile's selected layout.

### macOS extended gamepads

```xml
<controller schema="1" id="example.arcade-stick" name="Arcade Stick"
            version="1.0" driver="gamecontroller" layout="standard">
  <match vendor="Example Arcade Stick"/>
  <buttons south="east" east="south" rightStick="none" capture="rightStick"/>
  <axes leftY="-leftY"/>
</controller>
```

Use at least one `<match>` and up to one each of `<buttons>` and `<axes>`. Attribute names are **destinations**. Values identify the input sources. An omitted assignment keeps its original source. To redirect a button, swap it or disable its old assignment with `none`. A source can feed only one destination. For example, the profile above assigns the right stick click to Capture and removes it from the game.

Use each of `leftX`, `leftY`, `rightX` and `rightY` once, including implicit defaults. Prefix a source with `-` to invert it. TeleOS converts GameController stick Y to down-positive before applying your mapping.

### Raw HID reports

This example maps a compact directional pad. The [full example](Examples/Controllers/Cloud%20Pad/Controller.xml) adds analog sticks, triggers, shoulders and two reserved console buttons.

```xml
<controller schema="1" id="example.pocket" name="Pocket Pad"
            version="1.0" driver="hid" layout="standard">
  <device vendorID="0xf00d" productID="0x1234" product="Example Pocket Pad"
          transport="USB" usage="gamepad"/>
  <report id="1" bytes="3">
    <button name="south" byte="1" bit="0"/>
    <button name="east" byte="1" bit="1"/>
    <button name="home" byte="1" bit="2"/>
    <button name="capture" byte="1" bit="3"/>
    <hat byte="2"/>
  </report>
</controller>
```

Specify exactly one `<device>` with all five attributes. The match requires vendor ID (1–65535), product ID (0–65535), exact product name, transport (`USB`, `Bluetooth` or `Bluetooth Low Energy`), and Generic Desktop usage (`gamepad` or `joystick`). Optional `<match>` elements identify any macOS fallback.

Specify one complete `<report>` with `id` from 0 to 255 and `bytes` up to 512. For a numbered report the length **includes** the leading ID byte, reserved at offset 0. For unnumbered reports use `id="0"` and start data at byte 0. Other report IDs and lengths are ignored. Map at least one field. Offsets and bits start at 0. Fields cannot overlap or target the same control twice. Unmapped controls stay neutral.

| Element | Attributes and interpretation |
| --- | --- |
| `button` | `name`, `byte`, `bit`. Bit 0 is the least significant bit. A set bit means pressed |
| `hat` | `byte`, optional `shift` (0–4, default 0), optional `first` (0 or 1, default 0). A four-bit value starts at Up, then proceeds clockwise through eight directions. Other values are neutral. A hat occupies all four directional controls |
| `axis` | `name`, `byte`, `format`. Choose `u8`, `s8`, `u16le`, `s16le`, `u16be` or `s16be`. Optional `min`, `center` and `max` default to the full range and its midpoint rounded up. Require `min < center < max`. Set `invert="true"` to reverse the result |
| `trigger` | `name` (`leftTrigger` or `rightTrigger`), `byte` and optional `min` and `max`. Defaults are 0 and 255. Values scale to 0–1 |

Sticks scale independently on either side of the center, clamp to −1 through 1 and use a dead zone below 0.11. Left and Up are negative.

## Standard controls

| Game button indexes | Names in the same order |
| --- | --- |
| 0–3 | `south`, `east`, `west`, `north` |
| 4–7 | `leftShoulder`, `rightShoulder`, `leftTrigger`, `rightTrigger` |
| 8–11 | `view`, `menu`, `leftStick`, `rightStick` |
| 12–15 | `up`, `down`, `left`, `right` |
| Console only | `home` and `capture` |

The standard layout uses south/east/west/north for Select, Back, Details and the secondary action. The Switch layout uses east/south/north/west. Set the layout independently of physical button positions. See the [cartridge input contract](CARTRIDGE-SPEC.md#player-limits-and-controller-order).

Home stays native on a macOS extended gamepad. Menu + View also opens Home. The [macOS Share button](https://developer.apple.com/documentation/gamecontroller/gcinputbuttonshare-87tha) can supply Capture. A press takes one screenshot on a TeleOS screen or in a foreground game. A held button does not repeat. Neither reserved button appears as a game input.

## Built-in drivers

[Switch Pro](Controllers/Nintendo%20Switch%20Pro%20Controller/Controller.xml) and [Wireless HORIPAD](Controllers/Wireless%20HORIPAD/Controller.xml) use bundled-only drivers. TeleOS verifies the Bluetooth identity and the complete HID descriptor before enabling native output. Both models report Capture as bit 5 of byte 2 in a `0x3f` report or byte 4 in a `0x30` report, including the ID. See the [Switch report tables](https://github.com/dekuNukem/Nintendo_Switch_Reverse_Engineering/blob/master/bluetooth_hid_notes.md) and [protocol decoder](Sources/CartridgeKit/SwitchPad.swift).

Use `make test` for parser, collision and report fixtures. Use `scripts/smoke.sh --offscreen --library --quick` for packaging, import, refresh and simulated capture through both personal profiles. See [Testing](docs/TESTING.md) for hardware checks.
