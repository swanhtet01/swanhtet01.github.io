# Shop checkout preview image provenance

These three PNGs are unchanged English Shop checkout widget renders from the
private native-render artifact `14733431477`, run `44966413579`, at source
`fcf8f3190b6245097c1b828633adbd05cce26814`. The original 18-image archive was
1,704,204 bytes with SHA-256
`c1836d4045d68a06ccb76582e84b4167e8aa43299e40e474fcecb943c2b02a91`.
The captures show synthetic product records and sample MMK values. They are
static widget renders, not installed-app, payment integration, live inventory,
or merchant evidence. Controls pictured do not perform a sale on this website.

The embedded generic grocery photographs have no branded packages. Their
source records are in `mobile/shop_pos/test/assets/grocery_photos/ledger.json`
in the Shop app source. The original-file pages, authors, terms, and source
digests are:

| Item | Author | Reuse basis | Original JPEG SHA-256 | Source |
| --- | --- | --- | --- | --- |
| Banana | ZooFari | Author released to public domain worldwide | `73d51b6e4f878cfc8cb258e04893b931775e79a54870772daf49ba185fb12bb9` | <https://commons.wikimedia.org/wiki/File:Banana_Fruit.JPG> |
| Mango | Saidismailanik | CC0 1.0 Universal Public Domain Dedication | `2a6bd2e7bbadc87853604216b6c7e2e3e7fe38a899295da455cba606edfd8405` | <https://commons.wikimedia.org/wiki/File:A_ripe_yellow_mango_2025.jpg> |
| Red apple | Fructibus | CC0 1.0 Universal Public Domain Dedication | `4de1eb5c433f10867327d8b6303bfc45635028e8c0eb416f167f10ddf3dbdf08` | <https://commons.wikimedia.org/wiki/File:Red_apple_on_a_plate_2017_A.jpg> |
| Red onion | Eoin Kilfeather | Author released to public domain worldwide | `ea7ad3bc36734e3f6ae76f6f0fa891bc7688c9dc948559f6299bb701e5396035` | <https://commons.wikimedia.org/wiki/File:Red_onion.jpg> |
| Red tomato | Nat1620 | CC0 1.0 Universal Public Domain Dedication | `2972c978b0ea9bd05164161184cd53f44335df49bec8767cede7c3e3e8d4e2f2` | <https://commons.wikimedia.org/wiki/File:Red_tomato.jpg> |

The Shop photo ledger records each original image SHA-256 and the committed PNG
derivative SHA-256. It says source photographs were checked against Commons
checksums on 2026-10-22. The images in these renders are derivatives of those
ledgered assets. The capture SHA-256 values below are listed here and pinned in
the landing-page source test; they are not Git object IDs.

Viewport captures:

| File | Pixels | SHA-256 |
| --- | --- | --- |
| `shop-checkout-390-en.png` | 390 x 844 | `4ac85b9bbbeb9bd05b30f1e86501bffb04a83a998d09607d978ab4d7bd4baf20` |
| `shop-checkout-820-en.png` | 820 x 1000 | `13bc517a8601cae077ed41722e4f12356ea9d358528aa629b27c15d686f72e41` |
| `shop-checkout-1200-en.png` | 1200 x 900 | `c773b8bc6f6ba9d51292829dbfac2e0b940d80aa46776279b37bfea485364402` |

## Local landing-page crops

The English phone landing page uses `shop-checkout-390-sale-sheet-en.png`, a
literal 390 x 420 pixel crop at x=0, y=424 from the unchanged 390 x 844 native
render above. It brings the bright sample basket and sale total into the phone
first fold. No pixel retouching or UI reconstruction was applied. Its SHA-256
is `e81ee0b9b53fa7abaef8b2d227185aac0fc0ebf5c5e9e0c083a5412335e577d2`.

The Burmese page uses a language-neutral strip made from five 58 x 58 pixel
crops of the grocery photographs already embedded in the 1200 x 900 render.
The crops contain no app labels or controls and are decorative only; page copy
and the workflow list remain Burmese. They are not a localized app capture.
Crop boxes use ImageMagick x,y offsets from the unchanged source render:

| Asset | Source crop | SHA-256 | Photo source record above |
| --- | --- | --- | --- |
| `shop-grocery-photos/banana.png` | `58x58+248+270` | `11d73229407a68282598155f344cfa1fcce8e7c4575d0965d34fd11e481697a0` | Banana / ZooFari |
| `shop-grocery-photos/mango.png` | `58x58+248+365` | `b65f1ca2ae172c6475132fd3f6c268e4062c4ee7f920d40c879c1fa3126d72e8` | Mango / Saidismailanik |
| `shop-grocery-photos/apple.png` | `58x58+248+457` | `cf3010fafeb4c94335ca8cf57899cca95e38d7af00ec5db22ec53f3d2e7ee2f6` | Red apple / Fructibus |
| `shop-grocery-photos/onion.png` | `58x58+248+550` | `d4758261c5fa7fffe6e5618d470fbffff8e6b2d28c39eb06a5a0c22d2c0d2896` | Red onion / Eoin Kilfeather |
| `shop-grocery-photos/tomato.png` | `58x58+248+642` | `76b149eee7b1c9913be9dc5e093b5541578c619335242fcf66400bbdbc89f1df` | Red tomato / Nat1620 |

The food photo derivatives retain the original authors and public-domain/CC0
reuse bases documented above. Both crops and screenshots remain illustrative
source-render assets, not installed, payment, inventory, or merchant evidence.
