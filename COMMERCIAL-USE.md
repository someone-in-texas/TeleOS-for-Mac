# Commercial use of TeleOS

TeleOS is free to download. You’re welcome to build a business around it, whether you sell your first game, set up a Mac for a family, or ship a living-room console under your own brand.

## Selling your game

You choose the price, storefront, and license for your original game. You can keep your source repository private. You don’t need to register with TeleOS or get approval to publish. We charge no fees and take no share of your sales.

A simple way to sell a game is to offer a ZIP containing `cartridge.xml` and the ready-to-play files. Buyers unzip it and choose **Add Game → Add Manually… → Choose Local** using the keyboard or mouse in a normal TeleOS window. See the [cartridge specification](CARTRIDGE-SPEC.md) for the folder layout.

You can also [create a shop](SHOP-SPEC.md#independent-developer-access) with a link to your own checkout. Encourage players to add the shop in **Discover**. Your service handles payment and delivery. All official TeleOS games remain free.

If you want purchase verification, you can build it into the game. For example, a game can use `network="https"` to check a purchase with your server once, then let the player continue offline. Explain any account or internet requirements before purchase. We encourage offline play, minimal data collection, and a way to restore access on a new Mac.

## Selling hardware and services

You can sell a Mac with TeleOS preinstalled, bundle it with controllers, and charge for setup, customization, or support. If you include games from other developers, check that their licenses allow you to distribute them with the device.

Please tell buyers what the price covers and where they can [get TeleOS for free](https://github.com/someone-in-texas/TeleOS-for-Mac).

## Using the TeleOS name and logo

Use your own brand and identify who sells and supports the product. You can describe compatibility or say that TeleOS is installed. For example, a shop could advertise a “Refurbished Mac mini with TeleOS preinstalled” and list its own support details.

Avoid claims like “Official TeleOS Console” or “TeleOS Certified” unless the project has authorized them. Using the name or logo must not imply an affiliation, sponsorship, or endorsement you don’t have. The [media notice](NOTICE) covers the logo and other supplied media.

## Common questions

**Can I sell a modified version of a free game?**

Check the licenses for both the code and the assets. A free download alone doesn’t give you permission to sell a fork. For example, Comet Run’s source uses the MIT license, while its artwork and audio have separate terms.

**Can I charge for a copy of TeleOS itself?**

The [MIT license](LICENSE) permits selling copies of the software. Include the copyright and permission notices with copies or substantial portions. Keep the [media notice](NOTICE) with any supplied media you redistribute under its terms. We encourage sellers to charge for their own work and make clear that the official version is free.

*This guide explains how the existing license and media notice apply. It adds no new license terms.*
