# Shop preview image provenance

The English Shop checkout images were first sourced from private Native
render artifact `14733431477`, run `44966413579`, at source
`fcf8f3190b6245097c1b828633adbd05cce26814`. Their desktop and tablet PNGs
remain byte-identical to the source-equivalent Native render below. The old phone
checkout image remains documented for history and is not emitted to the site.

The Burmese desktop and tablet Shop checkout images are copied unchanged from
private Native run `46336555808`, artifact `15343341073`,
`supermega-shop-flutter-renders-680c896a2f7d02df90110fbd29bdca943ce4b535`,
bound to Shop source `fbe21d35301c785273b8ae6ba3f6add6611373cf`. The downloaded
archive was 1,688,488 bytes, SHA-256
`afe88d82068971e62520b0445685157f49fd858595de69f4896455a281aa37fa`. Selected
PNG identities:

| Asset | Pixels | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| `shop-checkout-820-my.png` | 820 x 1000 | 148,498 | `d2b7a96c979f18c23f8a802a84b4a6e46b0a28e842321e5ce6ab141c3b752327` |
| `shop-checkout-1200-my.png` | 1200 x 900 | 169,919 | `56bb2e3cf450a10998168e9cfd766de4a9a640a04c3581fc6197aa85c2a57cdb` |
| `shop-checkout-390-my.png` (historical; not emitted) | 390 x 844 | 66,375 | `69cd596eb126acb032edad6c74da399ffac02688ff00bafc394fdf6f672ea675` |

## Phone captures and app-source equivalence

The retained 390 x 844 phone captures are the clean Sell-screen frames from
Native run `46440577146`, artifact `15392102885`, produced on historical Shop
PR #752 head `66229b44ad8723063eb4b854b4b508f07571e9f4`. Current Shop app source is
draft PR #756 head `b5922e8bbfd7b8ec24013aeeba0e6fd3b568ddaf`. GitHub tree read-back
confirms both commits have the same `mobile/shop_pos` subtree
`06cc5cea38c22c8f62e7527a6819ed5232db9fb5`. These images are therefore
source-equivalent to that subtree, but were not captured from a #756 run. The
Native artifact is 1,688,488 bytes with SHA-256
`805924ab7ed7d7ceabd1c82411339e0381c213fa201fd1c5c9baed969644bf6d`.
The run produced synthetic Flutter widget renders; it does not establish a
completed sale, installed-app behavior, device acceptance, or merchant use.

| Native archive filename | Website source filename | Pixels | Bytes | SHA-256 |
| --- | --- | ---: | ---: | --- |
| `shop_sell_390_en.png` | `shop-sell-390-en.png` | 390 x 844 | 87,387 | `a90bb0826e8a3ebb47af4106576f52770fa6dec4cc6127a94a18dc2b3a93e99a` |
| `shop_sell_390_my.png` | `shop-sell-390-my.png` | 390 x 844 | 99,133 | `f88e7ec2ec7666f242e410653c86b14227bd9db21dd4ff9b5ca61f3b8b0ecf2f` |

All six retained phone/tablet/desktop source files were read from that same
artifact; the four wider checkout images match the existing English and Burmese
website assets byte for byte. The retained phone frame is a Sell screen, not a
checkout screen, and is not emitted to the public site.

All captures show synthetic product records and sample MMK values. They are
static Flutter widget renders, not installed-app, payment integration, live
inventory, device, or merchant evidence. Controls pictured do not perform a
sale on this website. Burmese page copy is a working translation and still
needs fluent review.

## Visual-use review for this candidate

- The retained 390 x 844 phone Sell frames come from the Native run on PR #752
  head
  `66229b44ad8723063eb4b854b4b508f07571e9f4`; the same `mobile/shop_pos`
  subtree appears in current draft PR #756 head
  `b5922e8bbfd7b8ec24013aeeba0e6fd3b568ddaf`. This is source equivalence, not
  a render produced by #756, and the phone frames are not emitted to the public
  site. The 820 x 1000 tablet and 1200 x 900 desktop checkout frames match
  images from that same Native artifact. At widths through 760 px, the Shop
  page hides the checkout picture and shows an HTML sample-sale card. From
  761–900 px it uses the tablet frame; above 900 px it uses the desktop frame.
- The visible caption is concise: illustrative sample data, and no sale or
  payment is processed on the page. The exact capture details remain here.
- Each Shop locale route shows one primary visual and one caption. The old
  repeated crop strip and retained phone Sell frames are not emitted. The
  full-width desktop placement keeps the interface type larger than the earlier
  two-column hero treatment.
- This is private review material. Burmese copy still requires fluent review;
  it is not publication or product-acceptance evidence.

The embedded generic grocery photographs have no branded packages. Their
source records are in `mobile/shop_pos/test/assets/grocery_photos/ledger.json`
in the Shop app source. The five exact fixture labels and units below are the
same records visible in each selected English and Burmese render. The ledger
maps each visible product photo to its original source and packaged derivative;
these are synthetic examples, not a merchant catalog or product endorsement.

| Exact synthetic item/unit (EN / MY) | Packaged fixture photo | Author and reuse terms | Original JPEG SHA-256 | Source page |
| --- | --- | --- | --- | --- |
| Bananas (bunch) / ငှက်ပျောသီး (တစ်ဖီး) | `banana.png` — SHA-256 `215eec169ebab2b0b3ec0a1c29e12da5a14506b8bbed3e9068c664ad5d8843e1` | ZooFari; released to the public domain worldwide by author | `73d51b6e4f878cfc8cb258e04893b931775e79a54870772daf49ba185fb12bb9` | [Banana Fruit.JPG](https://commons.wikimedia.org/wiki/File:Banana_Fruit.JPG) |
| Mango (each) / သရက်သီး (တစ်လုံး) | `mango.png` — SHA-256 `f51a4e21117a2d1f73e728ee3fcb781a7f76111ab3665def1a8f251b9dad8208` | Saidismailanik; CC0 1.0 Universal Public Domain Dedication | `2a6bd2e7bbadc87853604216b6c7e2e3e7fe38a899295da455cba606edfd8405` | [A ripe yellow mango 2025.jpg](https://commons.wikimedia.org/wiki/File:A_ripe_yellow_mango_2025.jpg) |
| Red apple (each) / ပန်းသီးနီ (တစ်လုံး) | `apple.png` — SHA-256 `17793a45bcb0ec159159ccc7ec0dbc733ef33d63443a1b33341ad94ebd7d8454` | Fructibus; CC0 1.0 Universal Public Domain Dedication | `4de1eb5c433f10867327d8b6303bfc45635028e8c0eb416f167f10ddf3dbdf08` | [Red apple on a plate 2017 A.jpg](https://commons.wikimedia.org/wiki/File:Red_apple_on_a_plate_2017_A.jpg) |
| Red onions (500 g) / ကြက်သွန်နီ (၅၀၀ ဂရမ်) | `onion.png` — SHA-256 `ca824dd32f9f402091cdcfaaae304b3ef04870c7759078b916d686077ed02d74` | Eoin Kilfeather; released to the public domain worldwide by author | `ea7ad3bc36734e3f6ae76f6f0fa891bc7688c9dc948559f6299bb701e5396035` | [Red onion.jpg](https://commons.wikimedia.org/wiki/File:Red_onion.jpg) |
| Red tomato (each) / ခရမ်းချဉ်သီးနီ (တစ်လုံး) | `tomato.png` — SHA-256 `7949c62bb89f1408ed861f6fd6793760eeeb568f012497b349cf06a7c78518cf` | Nat1620; CC0 1.0 Universal Public Domain Dedication | `2972c978b0ea9bd05164161184cd53f44335df49bec8767cede7c3e3e8d4e2f2` | [Red tomato.jpg](https://commons.wikimedia.org/wiki/File:Red_tomato.jpg) |

The cited Commons file pages were rechecked on 2026-11-30 for the authors and
stated public-domain/CC0 terms. The selected renders are hash-pinned above;
the underlying product thumbnails are hash-pinned here. Attribution is retained
as a courtesy even where the public-domain dedication does not require it.

The Shop photo ledger records each original image SHA-256 and the committed PNG
derivative SHA-256. It says source photographs were checked against Commons
checksums on 2026-10-22. The images in these renders are derivatives of those
ledgered assets. The capture SHA-256 values below are listed here and pinned in
the landing-page source test; they are not Git object IDs.

Viewport captures:

| File | Pixels | SHA-256 |
| --- | --- | --- |
| `shop-checkout-390-en.png` (historical; not emitted) | 390 x 844 | `4ac85b9bbbeb9bd05b30f1e86501bffb04a83a998d09607d978ab4d7bd4baf20` |
| `shop-checkout-820-en.png` | 820 x 1000 | `13bc517a8601cae077ed41722e4f12356ea9d358528aa629b27c15d686f72e41` |
| `shop-checkout-1200-en.png` | 1200 x 900 | `c773b8bc6f6ba9d51292829dbfac2e0b940d80aa46776279b37bfea485364402` |
| `shop-checkout-820-my.png` | 820 x 1000 | `d2b7a96c979f18c23f8a802a84b4a6e46b0a28e842321e5ce6ab141c3b752327` |
| `shop-checkout-1200-my.png` | 1200 x 900 | `56bb2e3cf450a10998168e9cfd766de4a9a640a04c3581fc6197aa85c2a57cdb` |

## Historical local landing-page crops (not emitted by this candidate)

The earlier English phone landing-page crop, `shop-checkout-390-sale-sheet-en.png`,
was a literal 390 x 420 pixel crop at x=0, y=424 from the unchanged 390 x 844
native render above. No pixel retouching or UI reconstruction was applied. Its
SHA-256 is `e81ee0b9b53fa7abaef8b2d227185aac0fc0ebf5c5e9e0c083a5412335e577d2`.
The full English phone capture, its crop, and the historical 390 x 844 Sell
frame are provenance assets and are not emitted by the current public build.
At phone widths, the public Shop page uses the HTML sample-sale card described
above.

The earlier Burmese page used a language-neutral strip made from five 58 x 58
pixel crops of grocery photographs already embedded in the 1200 x 900 render.
Those decorative crops have been replaced in this candidate by the actual
localized Native tablet and desktop renders documented above.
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
