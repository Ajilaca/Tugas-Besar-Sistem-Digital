# Bit-Exact Calculation Step Range Log (Tiny ResNet-8, Q5.7, GAP = sum9)

Measured across **all 10,000 MNIST test images** using bit-exact integer arithmetic (`fc.weight` pre-divided by 9). Verified test accuracy: **99.04%**.

- `Q5.7` scale = `128` (`2^7`), range `[-2048, +2047]` = `[-16.0, +15.9921875]`.
- `Q?.14` scale = `16384` (`2^14`) for MAC products and accumulators (before `(acc + 64) >> 7`).
- `Min Signed Bits` is the smallest two's-complement bit-width that holds `[int_min, int_max]` without overflow.

| # | Calculation Step | Format | Int Min | Int Max | Real Min | Real Max | Min Signed Bits | Notes |
|---:|---|---|---:|---:|---:|---:|---:|---|
| 1 | `input (10x10 grayscale)` | `Q5.7` | `0` | `128` | `+0.0000` | `+1.0000` | **9b** | 8-bit [0..255] mapped to Q5.7 [0..128] |
| 2 | `conv1 :: single product (a*w)` | `Q?.14` | `-33,536` | `24,448` | `-2.0469` | `+1.4922` | **17b** | 12b x 12b product bounds (a in [0,128], w in [-262,191]) |
| 3 | `conv1 :: worst partial sum bound` | `Q?.14` | `-110,863` | `110,863` | `-6.7665` | `+6.7665` | **18b** | Guaranteed bound on intermediate acc across all 9 MACs (+bias) |
| 4 | `conv1 :: final acc (before >>7)` | `Q?.14` | `-66,720` | `36,428` | `-4.0723` | `+2.2234` | **18b** | Final MAC accumulator after 9 MACs + (bias<<7) |
| 5 | `conv1 :: after (acc+64)>>7` | `Q?.7` | `-521` | `285` | `-4.0703` | `+2.2266` | **11b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 6 | `conv1 :: stored Q5.7 output` | `Q5.7` | `0` | `285` | `+0.0000` | `+2.2266` | **10b** | ReLU + clamp [-2048,2047] (clamped values: 0) |
| 7 | `layer1.conv1 :: single product (a*w)` | `Q?.14` | `-32,490` | `26,220` | `-1.9830` | `+1.6003` | **16b** | 12b x 12b product bounds (a in [0,285], w in [-114,92]) |
| 8 | `layer1.conv1 :: worst partial sum bound` | `Q?.14` | `-180,233` | `180,233` | `-11.0005` | `+11.0005` | **19b** | Guaranteed bound on intermediate acc across all 36 MACs (+bias) |
| 9 | `layer1.conv1 :: final acc (before >>7)` | `Q?.14` | `-65,716` | `44,020` | `-4.0110` | `+2.6868` | **18b** | Final MAC accumulator after 36 MACs + (bias<<7) |
| 10 | `layer1.conv1 :: after (acc+64)>>7` | `Q?.7` | `-513` | `344` | `-4.0078` | `+2.6875` | **11b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 11 | `layer1.conv1 :: stored Q5.7 output` | `Q5.7` | `0` | `344` | `+0.0000` | `+2.6875` | **10b** | ReLU + clamp [-2048,2047] (clamped values: 0) |
| 12 | `layer1.conv2 :: single product (a*w)` | `Q?.14` | `-59,856` | `36,120` | `-3.6533` | `+2.2046` | **17b** | 12b x 12b product bounds (a in [0,344], w in [-174,105]) |
| 13 | `layer1.conv2 :: worst partial sum bound` | `Q?.14` | `-125,875` | `125,875` | `-7.6828` | `+7.6828` | **18b** | Guaranteed bound on intermediate acc across all 36 MACs (+bias) |
| 14 | `layer1.conv2 :: final acc (before >>7)` | `Q?.14` | `-73,408` | `61,101` | `-4.4805` | `+3.7293` | **18b** | Final MAC accumulator after 36 MACs + (bias<<7) |
| 15 | `layer1.conv2 :: after (acc+64)>>7` | `Q?.7` | `-573` | `477` | `-4.4766` | `+3.7266` | **11b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 16 | `layer1.conv2 :: stored Q5.7 output` | `Q5.7` | `-573` | `477` | `-4.4766` | `+3.7266` | **11b** | clamp [-2048,2047] (clamped values: 0) |
| 17 | `layer1.add (o2 + shortcut)` | `Q?.7` | `-573` | `477` | `-4.4766` | `+3.7266` | **11b** | Residual elementwise addition before ReLU |
| 18 | `layer1.out (ReLU + Q5.7)` | `Q5.7` | `0` | `477` | `+0.0000` | `+3.7266` | **10b** | Stored block output (clamped values: 0) |
| 19 | `layer2.conv1 :: single product (a*w)` | `Q?.14` | `-29,574` | `20,511` | `-1.8051` | `+1.2519` | **16b** | 12b x 12b product bounds (a in [0,477], w in [-62,43]) |
| 20 | `layer2.conv1 :: worst partial sum bound` | `Q?.14` | `-87,259` | `87,259` | `-5.3259` | `+5.3259` | **18b** | Guaranteed bound on intermediate acc across all 36 MACs (+bias) |
| 21 | `layer2.conv1 :: final acc (before >>7)` | `Q?.14` | `-42,201` | `31,173` | `-2.5757` | `+1.9026` | **17b** | Final MAC accumulator after 36 MACs + (bias<<7) |
| 22 | `layer2.conv1 :: after (acc+64)>>7` | `Q?.7` | `-330` | `244` | `-2.5781` | `+1.9062` | **10b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 23 | `layer2.conv1 :: stored Q5.7 output` | `Q5.7` | `0` | `244` | `+0.0000` | `+1.9062` | **9b** | ReLU + clamp [-2048,2047] (clamped values: 0) |
| 24 | `layer2.conv2 :: single product (a*w)` | `Q?.14` | `-22,448` | `20,740` | `-1.3701` | `+1.2659` | **16b** | 12b x 12b product bounds (a in [0,244], w in [-92,85]) |
| 25 | `layer2.conv2 :: worst partial sum bound` | `Q?.14` | `-105,733` | `105,733` | `-6.4534` | `+6.4534` | **18b** | Guaranteed bound on intermediate acc across all 72 MACs (+bias) |
| 26 | `layer2.conv2 :: final acc (before >>7)` | `Q?.14` | `-43,023` | `37,895` | `-2.6259` | `+2.3129` | **17b** | Final MAC accumulator after 72 MACs + (bias<<7) |
| 27 | `layer2.conv2 :: after (acc+64)>>7` | `Q?.7` | `-336` | `296` | `-2.6250` | `+2.3125` | **10b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 28 | `layer2.conv2 :: stored Q5.7 output` | `Q5.7` | `-336` | `296` | `-2.6250` | `+2.3125` | **10b** | clamp [-2048,2047] (clamped values: 0) |
| 29 | `layer2.shortcut :: single product (a*w)` | `Q?.14` | `-11,925` | `10,494` | `-0.7278` | `+0.6405` | **15b** | 12b x 12b product bounds (a in [0,477], w in [-25,22]) |
| 30 | `layer2.shortcut :: worst partial sum bound` | `Q?.14` | `-11,728` | `11,728` | `-0.7158` | `+0.7158` | **15b** | Guaranteed bound on intermediate acc across all 4 MACs (+bias) |
| 31 | `layer2.shortcut :: final acc (before >>7)` | `Q?.14` | `-6,988` | `7,404` | `-0.4265` | `+0.4519` | **14b** | Final MAC accumulator after 4 MACs + (bias<<7) |
| 32 | `layer2.shortcut :: after (acc+64)>>7` | `Q?.7` | `-55` | `58` | `-0.4297` | `+0.4531` | **7b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 33 | `layer2.shortcut :: stored Q5.7 output` | `Q5.7` | `-55` | `58` | `-0.4297` | `+0.4531` | **7b** | clamp [-2048,2047] (clamped values: 0) |
| 34 | `layer2.add (o2 + shortcut)` | `Q?.7` | `-323` | `321` | `-2.5234` | `+2.5078` | **10b** | Residual elementwise addition before ReLU |
| 35 | `layer2.out (ReLU + Q5.7)` | `Q5.7` | `0` | `321` | `+0.0000` | `+2.5078` | **10b** | Stored block output (clamped values: 0) |
| 36 | `layer3.conv1 :: single product (a*w)` | `Q?.14` | `-22,149` | `15,087` | `-1.3519` | `+0.9208` | **16b** | 12b x 12b product bounds (a in [0,321], w in [-69,47]) |
| 37 | `layer3.conv1 :: worst partial sum bound` | `Q?.14` | `-73,536` | `73,536` | `-4.4883` | `+4.4883` | **18b** | Guaranteed bound on intermediate acc across all 72 MACs (+bias) |
| 38 | `layer3.conv1 :: final acc (before >>7)` | `Q?.14` | `-35,513` | `17,429` | `-2.1675` | `+1.0638` | **17b** | Final MAC accumulator after 72 MACs + (bias<<7) |
| 39 | `layer3.conv1 :: after (acc+64)>>7` | `Q?.7` | `-277` | `136` | `-2.1641` | `+1.0625` | **10b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 40 | `layer3.conv1 :: stored Q5.7 output` | `Q5.7` | `0` | `136` | `+0.0000` | `+1.0625` | **9b** | ReLU + clamp [-2048,2047] (clamped values: 0) |
| 41 | `layer3.conv2 :: single product (a*w)` | `Q?.14` | `-239,088` | `273,360` | `-14.5928` | `+16.6846` | **20b** | 12b x 12b product bounds (a in [0,136], w in [-1758,2010]) |
| 42 | `layer3.conv2 :: worst partial sum bound` | `Q?.14` | `-294,287` | `294,287` | `-17.9619` | `+17.9619` | **20b** | Guaranteed bound on intermediate acc across all 144 MACs (+bias) |
| 43 | `layer3.conv2 :: final acc (before >>7)` | `Q?.14` | `-165,992` | `168,471` | `-10.1313` | `+10.2827` | **19b** | Final MAC accumulator after 144 MACs + (bias<<7) |
| 44 | `layer3.conv2 :: after (acc+64)>>7` | `Q?.7` | `-1,297` | `1,316` | `-10.1328` | `+10.2812` | **12b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 45 | `layer3.conv2 :: stored Q5.7 output` | `Q5.7` | `-1,297` | `1,316` | `-10.1328` | `+10.2812` | **12b** | clamp [-2048,2047] (clamped values: 0) |
| 46 | `layer3.shortcut :: single product (a*w)` | `Q?.14` | `-37,878` | `19,902` | `-2.3119` | `+1.2147` | **17b** | 12b x 12b product bounds (a in [0,321], w in [-118,62]) |
| 47 | `layer3.shortcut :: worst partial sum bound` | `Q?.14` | `-38,097` | `38,097` | `-2.3253` | `+2.3253` | **17b** | Guaranteed bound on intermediate acc across all 8 MACs (+bias) |
| 48 | `layer3.shortcut :: final acc (before >>7)` | `Q?.14` | `-20,053` | `15,156` | `-1.2239` | `+0.9250` | **16b** | Final MAC accumulator after 8 MACs + (bias<<7) |
| 49 | `layer3.shortcut :: after (acc+64)>>7` | `Q?.7` | `-157` | `118` | `-1.2266` | `+0.9219` | **9b** | Scaled back to 7 fractional bits (before ReLU/clamp) |
| 50 | `layer3.shortcut :: stored Q5.7 output` | `Q5.7` | `-157` | `118` | `-1.2266` | `+0.9219` | **9b** | clamp [-2048,2047] (clamped values: 0) |
| 51 | `layer3.add (o2 + shortcut)` | `Q?.7` | `-1,330` | `1,317` | `-10.3906` | `+10.2891` | **12b** | Residual elementwise addition before ReLU |
| 52 | `layer3.out (ReLU + Q5.7)` | `Q5.7` | `0` | `1,317` | `+0.0000` | `+10.2891` | **12b** | Stored block output (clamped values: 0) |
| 53 | `gap_sum9 (sum of 3x3)` | `Q7.7` | `0` | `3,677` | `+0.0000` | `+28.7266` | **13b** | Pure 9-element sum (no divide by 9); fits 14-bit signed Q7.7 |
| 54 | `fc :: worst partial sum bound` | `Q?.14` | `-213,434` | `213,434` | `-13.0270` | `+13.0270` | **19b** | Guaranteed bound on intermediate FC acc across all 16 MACs (+bias) |
| 55 | `fc :: final logits acc` | `Q?.14` | `-34,869` | `97,573` | `-2.1282` | `+5.9554` | **18b** | Compare directly with argmax (no >>7 needed!) |
