# ET-8550 printing module

`ET8550Printing` is a Swift library for exact-size PDF preparation, CUPS discovery, and IPP validation. `et8550-print` is the terminal tool. It uses macOS 13 or later, Apple’s Swift tools, and the native CUPS commands.

From this directory, run `swift test` and `swift run et8550-print discover`. Use the queue name shown for your printer. Discovery reads capabilities from local CUPS.

```sh
swift run et8550-print calibration \
  --profile profiles/letter-plain.v1.json \
  --pattern letter-plain-long --output /tmp/letter-calibration.pdf

swift run et8550-print dry-run --queue YOUR_QUEUE \
  --profile profiles/letter-plain.v1.json --pdf /tmp/letter-calibration.pdf \
  --preview /tmp/letter-proof.pdf

swift run et8550-print validate --queue YOUR_QUEUE \
  --profile profiles/letter-plain.v1.json --pdf /tmp/letter-calibration.pdf
```

`dry-run` is offline and shows the proposed command and settings. `validate` checks advertised media, size, source, and job settings before sending a document-free IPP `Validate-Job`. A printer may accept a ticket even if the stock will misfeed. [IPP Validate-Job specification](https://www.rfc-editor.org/rfc/rfc8011.html#section-4.2.3)

Use `print` in place of `validate` for a physical sheet. The CLI verifies the prepared PDF and prompts for confirmation tied to that job. Check the stock, source, orientation, and Thick Paper setting at the printer before confirming. The tool requests one-sided output and `print-scaling=none` and leaves system printer defaults intact.

## Profiles

| Profile | Media | Feed |
| --- | --- | --- |
| `letter-plain.v1.json` | Letter / Plain Paper | Rear top feeder |
| `letter-cardstock-rear.v1.json` | Letter / Plain Paper, Thick Paper on | Rear top feeder |
| `letter-cardstock.v1.json` | Letter / Card Stock 1 | Manual rear slot |
| `envelope-6x9.v1.json` | 6 × 9 / Envelope | Rear top feeder |
| `envelope-6x9-cassette2.v1.json` | 6 × 9 / Envelope | Cassette 2 (`main`) |

Confirm the media setting appropriate for your stock. Epson documents Card Stock 1 and 2 for the manual slot. The custom envelope profiles require your printer and stock to support the size in the selected feed. The Thick Paper setting is a printer-panel check. [Epson paper loading and media guide](https://files.support.epson.com/docid/cpd5/cpd59879.pdf)

- `--pages 3,1-2` prepares pages in that order. `--rotation 90` turns landscape source artwork into portrait feed orientation. `--rotation 270` prepares the alternate orientation used by the Builder’s reload guide.
- `--offset-x-pt` and `--offset-y-pt` move artwork right and up after rotation. One point is 1/72 inch. Offsets preserve the sheet and may clip content near hardware margins.
- Profiles may specify independent `scaleCompensation.x` and `scaleCompensation.y` factors for uncompensated Letter plain paper in the rear feeder with Thick Paper off. Omit those fields for 1:1 output. Base any correction on your own repeated measurements and start from the original PDF.
- The module checks exact source and output page geometry. It rejects mismatched MediaBox and CropBox values, non-unit PDF UserUnit values, and unflattened annotations.

See [Physical calibration](CALIBRATION.md) for patterns and the observation recorder.

## Production checks

- Pair the exterior’s quarter-turn with the specific reload. Start with one card and confirm that the interior and exterior are both upright when folded. Track which short edge enters the feeder after the flip.
- Check page boxes and scale before printing. For artwork intended to bleed, inspect the prepared edge and compare it with the physical print. Feed alignment and printer expansion can affect edge coverage even with a zero-margin request. Check whether the driver applies enlargement when selecting borderless options. [Epson borderless guidance](https://files.support.epson.com/docid/cpd5/cpd59879/source/printers/source/troubleshooting/reference/problem_borderless.html)
- If a solid color is banded on paper, compare it with the prepared image and use the printer’s nozzle check when the preparation looks uniform. [Epson nozzle check](https://files.support.epson.com/docid/cpd5/cpd59879/helpcontents.html)
- Treat job status as a printer report. After a jam, check the envelope or sheet and confirm the previous job is clear before retrying. Confirm one sheet or side at a time when testing a new feed, orientation or stock.
