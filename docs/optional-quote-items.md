# When a quote line can be optional

Companion to CLAUDE.md § Forms. Which quotes offer the Optional toggle on a line item, where a product's Optional comes in, and how the app tells what the server supports.

## A quote offers the Optional toggle only where the server models it and the company opted in

**`BillingDocEditLayout._resolveOptionalLinesGate` offers the toggle on a quote only when the server models optional lines and, on a server that has the setting, the company has `show_is_optional_in_quotes` on.**

- **Optional lines** (`LineItem.isOptional`, `is_optional`): the client ticks them when approving, and the server leaves an unticked one out of the quote's total. Proven per company from what the server has sent, not a version: once its `InvoiceItem` has the field, every saved line comes back with `is_optional: false` (`QuoteRepository.serverModelsOptionalLines`).
- **The opt-in** (`company.settings.show_is_optional_in_quotes`, server default `false`, Workflow Settings → Quotes, overridable per client and group): the server has it when the company's settings carry the key or the server is a release with it (`ServerFeatures.optionalQuoteItemsSetting`; `optionalQuoteItemsSettingSupported`). The key alone is not proof: `CompanyTransformer` sends the company's *stored* settings, not the defaults, so a company that has not saved its settings since the upgrade lacks it, and then reads as off, the server's default. Read through `SettingsRepository.resolved` with the quote's client and `optionalQuoteItemsOptedIn` (the server may send `1` or `"true"`). A server from before the setting offers the toggle as it always did. The settings search shows the field only where the switch is (`SettingsSearchScope.supportsOptionalQuoteItems`).
- **Never on another document**: the server leaves an optional line out of any document's total, so an invoice, credit or purchase order line is never made optional.

## A product marked Optional goes onto a quote as an optional line

**`Product.isOptional` (`is_optional`, default `false`) makes the line optional when the product is picked onto a document that takes optional lines (`lineItemFromProduct(allowOptional:)`), and leaves any other line as it was.** A product that is not optional never unticks a line the user already ticked. The paths that fill a line from a product all pass the gate above: the desktop table's pick and its inline create, the line item picker, and the product's New Quote (which passes `allowOptional: true`, since only a server that has the field sends it).

- **The product form's switch** shows where the server stores the field (`ServerFeatures.productIsOptional`, or the server sends `show_is_optional_in_quotes`), the company opted in, and the quotes module is on — or whenever the product already has it, so it can always be switched off. Always sent on save, so switching it off reaches the server; a server without the field ignores the key.
- **A sortable Optional column** in the products list (`json_extract` on the payload) and an Optional row on the product's record when it is on.

Pinned by `line_item_for_product_test` (an optional product) and `product_tags_test` (the `is_optional` round-trip).
