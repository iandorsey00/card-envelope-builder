# Builder app

The native macOS editor saves editable `.cardenv` files locally. The card uses landscape US Letter with one full sheet per side. Both envelope sides use a landscape 6 × 9 inch sheet. New envelopes use the same layout as the batch editor. Existing postal and centered envelope layouts are preserved.

Add photos to either card side, edit the text, then use **Export PDF** for one surface or both sides of a card or envelope. Export reports text that exceeds its frame. Positioned projects also support an editable greeting, knockout label, artwork frame, QR frame, and fold guide.

## Rulers and alignment

Use **Canvas** to choose inches, millimeters, or points and toggle rulers, guides, and snapping independently. Drag down from the top ruler for a horizontal guide or right from the left ruler for a vertical guide. Drag a guide on the sheet to reposition it.

Open **Canvas → Manage Guides** to add, position, lock, unlock, or delete a guide using the keyboard or VoiceOver. Positions start at the top or left edge of the sheet. New guides start on the current surface. Choose **Both card sides** or **Both envelope sides** to share a guide at the same sheet coordinate. Guides saved in a project keep their positions when you change units, zoom, or printer profiles.

Drag artwork to snap its boundaries or visible text to guides, margins, folds, panel centers, and other objects. Dashed lines show alignment, dotted lines show a baseline match, and paired brackets show equal spacing. Hidden guides can still attract an object while snapping is enabled. Use **Canvas → Move Artwork** for precise positions, including a text object's first baseline. Use the **Edit** menu or Command-Z and Shift-Command-Z to undo and redo canvas edits.

Use **Templates → Save as Template** to save the design, positions, and guides. **New from Template** opens a fresh project. Rulers and guides appear only in the editor.

## Print setup

- **Cardstock** follows the media setting appropriate to your stock. For the rear feeder with Letter / Plain Paper, select the matching cardstock profile and confirm Thick Paper on the printer. Use the separate manual-slot profile for compatible Card Stock 1 media.
- **Second side** uses **Reload after printing the interior** on the exterior. The guide shows the end-over-end flip and the prepared proof changes from 90° to 270° so the orientations agree with the reload.
- **Envelopes** use the same print setup in the editor and **File → Envelope Batch…**. Choose front only, back only, or both sides. Fronts use Cassette 2 and backs use the rear top feeder.

Choose **Find queues** to select your printer. **Check printer settings** checks advertised options and runs IPP `Validate-Job`. **Exact job settings** shows the requested ticket. A successful validation checks reported capabilities. Verify physical fit, output orientation, and Thick Paper at the printer.

Use **Save proof** for the portrait preview. Use the landscape artwork PDF as input when following [the CLI workflow](../et8550-printing/README.md) with a rotation. This applies the rotation once.

## Address Book

Choose **File → Address Book** to add, edit, or delete saved addresses and set a default return address. New projects and address-book batches start with that default when it is ready to use. On the envelope, **Choose…** searches saved names and address lines. The address fields also accept manual text.

In the editor, use **Choose Recipients…** to set an ordered recipient list. The first recipient appears on the canvas and all selected recipients appear in print setup. In **Envelope Batch**, choose **From Address Book…** and select as many recipients as you need. The batch follows the selection order. You can also enter an unsaved recipient, edit the return address for this batch, and include a back inscription.

To migrate older batches, choose **Import Batch Addresses…** in Address Book. Select JSON files or search a local folder. The app copies senders and recipients, keeps the original files, and counts duplicate entries. Different addresses with the same name appear under **Needs review**. Add a name to **Names to flag for review** when you already know its address may be out of date. Use that filter to review the variants and keep the ones you need.

The address book lives in your macOS Application Support folder at `~/Library/Application Support/local.card-envelope-builder/AddressBook.json`. A document or template can contain the address text you enter or select. Keep real projects, templates, batch JSON, and proofs outside source repositories.

## Envelope batch

Choose **Import JSON…** in the batch window to work directly from a file. Use one array of strings for each address, with the name first. Each address can contain three to five lines. For example:

```json
{
  "schemaVersion": 1,
  "sender": ["Morgan Vale", "100 Sample Lane", "Example City, CA 00000"],
  "recipients": [
    ["Avery Finch", "101 Sample Lane", "Example City, CA 00000"]
  ],
  "back": {"occasion": "Winter Greeting", "year": "2027"}
}
```

Omit `back` to print fronts only. The 9 × 6 inch proofs align visible ink ½ inch from the top and left for the return address and ½ inch from the bottom and left for the inscription. The delivery address occupies the letter OCR read area. Names and the occasion use Bold, and addresses and the date use Regular. Helvetica Neue is the public default. Choose Helvetica Now Display if both faces are installed through Core Text or in `~/Library/Fonts`. Templates remember their typeface. **Use Typeface for New Envelopes** sets a local preference for new projects and batches.

Select a local ET-8550 queue. Follow the loading guide for one envelope at a time. The batch runs fronts through Cassette 2, then backs through the rear top feeder. Each **Ready** submits one side at actual size, High quality, and monochrome after a settings check. Inspect the envelope and choose **Printed** to advance. If the printer jams or submission can’t be confirmed, check the envelope and clear the previous job before using **Retry…**. Retry brings back the Ready prompt.

Imported addresses and batch progress stay in memory while the app is running. The source JSON stays where you chose it. **Save proof…** writes a PDF only to the location you choose. Printing passes one side to the selected local CUPS queue, whose spool is managed by macOS. Keep real address files and exported proofs outside source repositories.

## Build

Run `swift test` and `./build-app.sh` from this folder. Keep `../et8550-printing` adjacent. The app is built for the current Mac and signed locally. To choose an output location, pass an unused `.app` or `.zip` path to `build-app.sh`.
