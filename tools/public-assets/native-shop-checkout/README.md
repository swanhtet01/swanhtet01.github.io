# Shop preview image provenance

## Current website sample captures

These six English and Burmese Shop images were taken from the existing synthetic Flutter render artifact 17981081620, produced by Native run 52119486177 for draft PR #752 head 77f68c7b28d87595ab4b09c1519a0c47d56c9751. That head has source tree 6394f99d47decf42301627812fb3f14b911b15f6. The run used synthetic merge ea9b53f56d1d4bdd15a2c7eb2f9aad9067124073. GitHub reported archive SHA-256 a6847b4e614711186bcc63dc2a4ef6df44a05070e9d8e0df7a8811dad10d3e1f. Each extracted PNG was checked for dimensions and SHA-256 below.

| Website asset | Pixels | Bytes | SHA-256 |
| --- | --- | ---: | --- |
| shop-checkout-390-en.png | 390 x 844 | 41,592 | 1d23a0987670526169e3c463d6dd7869b8ea7c5776c1f244da1418a476add32f |
| shop-checkout-390-my.png | 390 x 844 | 51,559 | 4624a4c557e79cb27d0e3dee52f888ee8f0442363a73b2f6d67da263f84eb52f |
| shop-checkout-820-en.png | 820 x 1000 | 126,776 | d24c883fd853a300263058ad5fd9640d164095c720fec575986d25914c58f32d |
| shop-checkout-820-my.png | 820 x 1000 | 155,633 | 2720a0044d0141678e428c9094b25a3176147be69f7dd9f8a08c08ecf77780b6 |
| shop-checkout-1200-en.png | 1200 x 900 | 144,917 | 4d5a53f9fe3feda58fde3817cc8b346539d720806772fcc03e9f72790871d2d5 |
| shop-checkout-1200-my.png | 1200 x 900 | 175,711 | f608854e353282b426c3fff856eaf4d94b1898c943a005d850b1afdea889729e |

At phone widths the public page crops the lower portion of the actual 390-pixel capture to show the current sale basket and total legibly. It does not reconstruct app controls in HTML. The 820 and 1200 images show the full app sample. All renders contain fictional records. They are widget captures, not installed-app, payment integration, physical printer, device, or merchant acceptance. No sale or payment is processed on the website. The site must keep that disclosure visible. Burmese copy still needs fluent editorial review.

## Fixture photo rights

The generic grocery photographs have no branded packages. Their source ledger is mobile/shop_pos/test/assets/grocery_photos/ledger.json in the Shop app source. The ledger maps the fixture thumbnails to original sources and packaged derivatives. These are synthetic examples, not a merchant catalog or product endorsement.
| Exact synthetic item/unit (EN / MY) | Packaged fixture photo | Author and reuse terms | Original JPEG SHA-256 | Source page |
| --- | --- | --- | --- | --- |
| Bananas (bunch) / ငှက်ပျောသီး (တစ်ဖီး) | `banana.png` — SHA-256 `215eec169ebab2b0b3ec0a1c29e12da5a14506b8bbed3e9068c664ad5d8843e1` | ZooFari; released to the public domain worldwide by author | `73d51b6e4f878cfc8cb258e04893b931775e79a54870772daf49ba185fb12bb9` | [Banana Fruit.JPG](https://commons.wikimedia.org/wiki/File:Banana_Fruit.JPG) |
| Mango (each) / သရက်သီး (တစ်လုံး) | `mango.png` — SHA-256 `f51a4e21117a2d1f73e728ee3fcb781a7f76111ab3665def1a8f251b9dad8208` | Saidismailanik; CC0 1.0 Universal Public Domain Dedication | `2a6bd2e7bbadc87853604216b6c7e2e3e7fe38a899295da455cba606edfd8405` | [A ripe yellow mango 2025.jpg](https://commons.wikimedia.org/wiki/File:A_ripe_yellow_mango_2025.jpg) |
| Red apple (each) / ပန်းသီးနီ (တစ်လုံး) | `apple.png` — SHA-256 `17793a45bcb0ec159159ccc7ec0dbc733ef33d63443a1b33341ad94ebd7d8454` | Fructibus; CC0 1.0 Universal Public Domain Dedication | `4de1eb5c433f10867327d8b6303bfc45635028e8c0eb416f167f10ddf3dbdf08` | [Red apple on a plate 2017 A.jpg](https://commons.wikimedia.org/wiki/File:Red_apple_on_a_plate_2017_A.jpg) |
| Red onions (500 g) / ကြက်သွန်နီ (၅၀၀ ဂရမ်) | `onion.png` — SHA-256 `ca824dd32f9f402091cdcfaaae304b3ef04870c7759078b916d686077ed02d74` | Eoin Kilfeather; released to the public domain worldwide by author | `ea7ad3bc36734e3f6ae76f6f0fa891bc7688c9dc948559f6299bb701e5396035` | [Red onion.jpg](https://commons.wikimedia.org/wiki/File:Red_onion.jpg) |
| Red tomato (each) / ခရမ်းချဉ်သီးနီ (တစ်လုံး) | `tomato.png` — SHA-256 `7949c62bb89f1408ed861f6fd6793760eeeb568f012497b349cf06a7c78518cf` | Nat1620; CC0 1.0 Universal Public Domain Dedication | `2972c978b0ea9bd05164161184cd53f44335df49bec8767cede7c3e3e8d4e2f2` | [Red tomato.jpg](https://commons.wikimedia.org/wiki/File:Red_tomato.jpg) |

The cited Commons file pages were previously checked for the stated author and public-domain or CC0 terms. The original image hashes and packaged derivative hashes are retained in the Shop ledger. Attribution is retained here as a courtesy.

## Retained historical assets

The older shop-sell-390 files and shop-checkout-390-sale-sheet-en.png are kept in source for provenance and are not emitted by the public build. They must not be described as captures of the current app or merchant activity.
