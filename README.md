# Victim Cache Evaluation on Basys 3

CPE 5350 final project by Noah Tran, Brandon Han, and Cedar Summerset.

This project compares a direct-mapped level-one (L1) cache with two four-entry victim-cache variants. All three run the same word-aligned reads against the same backing memory. The comparison shows which workloads benefit from avoiding conflict misses and how many field-programmable gate array (FPGA) resources each design uses.

## Projects and files

| Design | Vivado project | Basys 3 bitstream |
|---|---|---|
| Direct-mapped baseline | [final_project.xpr](../final_project.xpr) | [baseline_5x5_filter.bit](../baseline_5x5_filter.bit) |
| Standard four-entry victim cache | [victim_cache.xpr](../../victim_cache/victim_cache.xpr) | [victim_cache_4entry_5x5_filter.bit](../../victim_cache/victim_cache_4entry_5x5_filter.bit) |
| Selective four-entry victim cache | [sel_victim.xpr](../../sel_victim/sel_victim.xpr) | [sel_victim_4entry_5x5_filter.bit](../../sel_victim/sel_victim_4entry_5x5_filter.bit) |

The [project archive](Cache%20Project%20Files.zip) contains portable copies of all three Vivado projects, the simulation runner, testbenches, and result logs. The [project report](Victim%20Cache%20Evaluation%20on%20Basys%203.docx) explains the architecture and evaluation in more detail. Keep the archive beside the report so its Appendix A link resolves.

## Cache architecture

- **Direct mapped.** The baseline has 64 lines of 16 bytes each, for 1 KiB of data. A miss fetches a full line from the backing read-only memory (ROM). Its benchmark reports zero victim hits and zero swaps. The `VIC_CACHE.sv` stub present in the baseline source folder is outside the registered Vivado design.
- **Standard victim.** A four-entry fully associative array saves lines evicted from the main cache. A victim hit returns the word and swaps the requested line with the line in main. The victim array uses least recently used (LRU) replacement.
- **Selective victim.** A sticky bit in each main slot and a hit-history bit per backing block guide placement. The controller can serve a victim hit without moving the line or put a refill straight into the victim cache.

The benchmark runner, board interface, and 32 KiB ROM are shared. The Artix-7 design divides the Basys 3 board clock from 100 MHz to 50 MHz. A main or victim hit takes 2 cycles (40 ns). A read requiring a refill takes 13 cycles (260 ns), and a swap adds 0 cycles.

## Build and program

1. Open the desired `.xpr` in AMD Vivado 2023.2 with Artix-7 support. When using the archive, extract it first and keep each `.xpr` beside its matching `.srcs` folder.
2. Confirm the design top is `TOP`, the part is `xc7a35ticpg236-1L`, and the sources include `test.mem` and `Basys3_Master.xdc`.
3. Choose **Generate Bitstream**. Vivado writes `TOP.bit` and the implementation reports under `<project>.runs/impl_1`.
4. Connect the Basys 3. In **Hardware Manager**, choose **Open Target → Auto Connect → Program Device** and select `TOP.bit` or a prebuilt bitstream from the project table.

## Run the benchmarks on the board

Set **SW14 up**, choose a trace with the switches below, then press **Center**. Each run starts with empty caches. **LED15** lights when the run finishes.

| SW13–SW10 | Trace | Reads |
|---|---|---:|
| `0000` | Repeat `AB` | 1,024 |
| `1000` | Repeat `AAAB` | 1,024 |
| `X100` | Repeat `ABCDE` | 1,000 |
| `XX10` | `A A B C D E F A` | 8 |
| `XXX1` | 5×5 median-filter input reads over a 128×30 image | 80,600 |

`1` means up, `0` means down, and `X` means either position. The filter trace replays the input reads of a 5×5 sliding window over the interior pixels.

| SW2–SW0 | Display counter |
|---|---|
| `000` | Completed reads |
| `001` | Main-cache hits |
| `010` | Victim-cache hits |
| `011` | Memory refills |
| `100` | Line swaps |
| `101` | Sum of request-to-response latency, in cycles |

The display is hexadecimal. **SW15 up** shows the high 16 bits and **SW15 down** shows the low 16 bits. For example, the selective cache's filter latency displays `0006` and `622B`, which combine to `0x0006622B` (418,347 cycles).

## Reproduce the simulations

Extract the [project archive](Cache%20Project%20Files.zip) to a short path and open PowerShell in the extracted directory. Run the shared Vivado Simulator (XSim) regression for all three designs.

```powershell
.\Run-Benchmark.ps1
```

To run one variant or use a custom Vivado installation, pass `-Variant` and `-VivadoBin` as needed.

```powershell
.\Run-Benchmark.ps1 -Variant Selective -VivadoBin 'C:\Xilinx\Vivado\2023.2\bin'
```

The runner checks addresses, returned words, latency, event counts, and both halves of the counter display. It writes logs to `sim-output`. The archive also includes focused cache tests and the original result excerpts under `evidence`.

## Results

### XSim benchmark latency

| Workload | Direct mapped (cycles) | Standard victim (cycles) | Selective victim (cycles) |
|---|---:|---:|---:|
| `AB` | 13,312 | 2,070 | 2,070 |
| `AAAB` | 7,680 | 2,070 | 2,070 |
| `ABCDE` | 13,000 | 2,055 | 2,055 |
| Eight-read revisit | 93 | 93 | 82 |
| 5×5 filter | 515,840 | 435,804 | 418,347 |

On the eight-read trace, selective serves the final `A` from the victim cache and saves one 11-cycle refill penalty. On the filter trace, direct, standard, and selective issued 32,240, 24,964, and 23,377 refills, respectively. Selective saved 1,587 refills and 4.0% of read-latency cycles compared with standard.

### Vivado implementation for the filter builds

| Design | Lookup tables (LUTs) | Flip-flops (FFs) | 36-kibibit block RAMs | Routed setup slack at 50 MHz |
|---|---:|---:|---:|---:|
| Direct mapped | 2,692 | 8,824 | 4 | +6.976 ns |
| Standard victim | 2,981 | 9,448 | 4 | +6.511 ns |
| Selective victim | 5,880 | 11,582 | 4 | +4.761 ns |

These are whole-design resource counts from the matched Vivado builds. Selective used 2,899 more LUTs and 2,134 more FFs than standard. Saved Vivado power estimates and timing reports are in the archive's `evidence/vivado` folder.

## References

- N. P. Jouppi, “Improving direct-mapped cache performance by the addition of a small fully-associative cache and prefetch buffers,” ISCA, 1990. [Paper](https://doi.org/10.1109/ISCA.1990.134547)
- D. Stiliadis and A. Varma, “Selective victim caching: A method to improve the performance of direct-mapped caches,” *IEEE Transactions on Computers*, 1997. [Paper](https://doi.org/10.1109/12.589235)
