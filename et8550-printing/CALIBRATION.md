# Physical calibration

Generate a pattern with `et8550-print calibration`. The supported patterns are `letter-plain`, `letter-plain-long`, `letter-cardstock`, `envelope-front`, and `envelope-back`. Use the matching profile. Standard gauges span 100 mm in each direction. The long Letter pattern uses 180 mm horizontally and 240 mm vertically. The envelope-back pattern leaves extra blank space for the flap. Check clearance on the actual stock.

To make one physical calibration print, run:

```sh
swift run et8550-print calibration-print --queue YOUR_QUEUE \
  --profile profiles/letter-plain.v1.json --pattern letter-plain \
  --results-dir calibration-results
```

Stay at the printer and confirm each sheet individually. If the paper jams or you suspect printhead contact, cancel on the Epson screen and stop testing. Record the incident before further calibration. The recorder also blocks another run in a results folder with an unresolved attempt.

Measure the crosshairs center to center. On an uncompensated sheet, crosshair A is 20 mm from the left and bottom edges. Subtract 20 mm from each reading to get X and Y offsets. The recorder calculates scale percentages from the reference spans and keeps them in the observation record. Apply profile changes separately after checking repeatability.

Save observations in JSON and use `null` for unmeasured values. These sample measurements are fictional.

```json
{
  "xOffsetMM": 0.5,
  "yOffsetMM": -0.3,
  "rotationDegreesClockwise": null,
  "horizontalSpanMM": 99.8,
  "verticalSpanMM": 100.0,
  "measurementMethod": "direct-measurement",
  "smudging": "none",
  "feed": "reliable",
  "suspectedPrintheadContact": false
}
```

```sh
swift run et8550-print record-calibration \
  --results-dir calibration-results --observation observation.json
```

Set `measurementMethod` to `photographic-estimate` for estimates from photos. Use `dimensionalAssessment` with the value `inconclusive` when a test cannot establish dimensional accuracy. Record smudging and feed observations separately. Keep calibration results out of the shared source tree.
