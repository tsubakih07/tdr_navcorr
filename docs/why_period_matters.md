# Why the choice of calibration leg matters: echo at flight level

Last updated December 10, 2026.

Two calibration legs of the same flight, 20241008I1, behaved very differently. Case `20241008I1_C1`
(08:34–08:44 UTC, 7.1 km) converged. Case `20241008I1_C3` (09:39–09:49 UTC, 3.1 km) did not
converge after 11 rounds. The difference is not in the radar or the aircraft. C3 was flown
through echo at flight level, and that triggers a bug in `cns_eldo_cai` that makes its
corrections wrong.

![alt text](img/cfac_convergence.png) ![alt text](img/cfac_convergence_c3.png)

Until the bug is fixed in Airborne-Radar-QC, choose calibration legs flown in clear air at flight
level. `0_find_period.py` now rejects windows with echo at flight level, and `3_run_navcorr.sh`
stops when a round is affected.

## What goes wrong

To compare the radar with the in-situ wind, `cns_eldo_cai` collects in-situ points in each
sweep. An in-situ point is a gate that meets all of these conditions:

- it is within 5 km of the aircraft;
- its ray is within 5.7° of horizontal (|sin elevation| < 0.1);
- it has echo above a very low threshold: −15 dBZ at 1 km, about −1 dBZ at 5 km;
- it has NCP ≥ 0.25 and SW ≤ 5 m/s.

It collects them even with the default in-situ weight of 0 (it also writes them to the
`SIS_E_*` files). It keeps the points of each sweep in arrays of 500 per radar (`vi_dhor`,
`vi_vdop`, `vi_vinsitu`, line 190 of `navigation/cns_eldo_cai.f`), and it does not check the
count. From point 501 on, it writes over other variables, and the corrections of that round are
wrong.

With cloud or rain all around the aircraft, a sweep holds up to about 1,650 such points. What
fills the arrays is echo at the aircraft's own altitude, close to it. Echo far away, or far above
or below, does not count.

Two tests confirmed the cause:

- **Bounds check.** A build of `cns_eldo_cai` with `-fcheck=bounds` stops on C3 at the first
  sweep with `Index '501' of dimension 2 of array 'vi_dhor' above upper bound of 500`. It runs
  through C1 without an error.
- **Larger arrays.** The rounds were repeated with a script that does in each round what soloiv
  does to `VR`. With the three arrays enlarged to 5000, C3 converges in 4–5 rounds: angle
  corrections below 0.005°, and range delay and altitude corrections within ±1 m. With the
  arrays as released, the same script reproduces the non-convergence of C3. C1 converges either
  way, with the same results.

## Flight 20241008I1

![Aircraft altitude and in-situ points per sweep for flight 20241008I1, with the candidate calibration legs](img/near_aircraft_echo.png)

*Figure 1. Flight 20241008I1 (N43RF, Hurricane Milton). Top: aircraft altitude. Bottom: in-situ
points per sweep, fore and aft, computed from the whole-flight CfRadial files with the conditions
above. The dashed line is the limit of 500. Gray bands mark the calibration legs of the table
below: `test` (case `20241008I1_test`) and the candidates C1–C5 of `0_find_period.py` before it
tested echo at flight level. The outbound leg at 7.1 km stays far below the limit, except for a
cloud passage from 08:53 to 09:09. The legs at 2–3 km are above the limit most of the
time.*

| Calibration leg | UTC | Altitude | Points per sweep, mean / max | Sweeps over 500 | Outcome |
|---|---|---|---|---|---|
| C1 | 08:34–08:44 | 7.1 km | 17 / 47 | 0 | converged |
| C2 | 09:05–09:15 | 7.1 km | 110 / 644 | 6 (2%), all 09:09:11–09:09:26 | not run |
| test | 09:18–09:28 | 7.1 km | 43 / 157 | 0 | ran normally |
| C3 | 09:39–09:49 | 3.1 km | 916 / 1606 | 77% | did not converge in 11 rounds |
| C5 | 10:35–10:45 | 3.1 km | 560 / 1603 | 44% | not run |
| C4 | 10:52–11:02 | 2.5 km | 363 / 1105 | 27% | not run |

These counts agree with the ones `cns_eldo_cai` logged for C1, C3 and test (correlation
0.93–1.00 sweep by sweep).

**Altitude helps, but only through the echo at flight level.** In this flight:

- **2–4 km:** every one of the 95 level 10-minute windows had sweeps over the limit, 78% of
  their sweeps on average.
- **7 km:** 25 of 47 level windows had no sweep over the limit. The rest were near the cloud
  passage at 08:53–09:09.

Two points from this flight:

- **3 km above ground was not enough here.** The legs at 2–3 km were flown inside the storm's
  cloud and rain.
- **A high leg is not automatically clear.** C2 is on the same 7.1 km leg as C1, but it crosses
  a cloud at 09:09. Shifted to 09:10–09:20, it has no sweep over the limit (at most 237 points).

**The rain test does not catch this.** It counts only gates of 20 dBZ or more within 15 km.
Cloud and light rain at flight level fall below that, but they are well above the in-situ
threshold of −15 to −1 dBZ. C3 passed it with a rain fraction of 0.07.

**`0_find_period.py` now tests the echo at flight level** (`--max-insitu`, 500 by default). It
counts the same gates as `cns_eldo_cai`, from `DBZ`, `SQI`, `WIDTH` and `VEL`. Its counts are the
ones in Figure 1 and the table. In this flight, the test rejects C3, C4, C5 and the old C2, and
leaves 14 of 329 windows, all on the 7.1 km leg. The candidates are now C1 (08:34–08:44) and a
new C2 (09:14–09:24, at most 237 points). The panel *Echo at flight level* of `candidates.png`
shows the count of every sweep with the limit (user guide, Figure 4).

## Tips for choosing a calibration leg

1. **Pick a calibration leg in clear air at the aircraft's altitude.** In hurricane flights,
   these are usually on the high outbound and inbound legs, outside the storm's cloud. This is
   one reason for the advice in the [user guide](user_guide.md#4-choose-a-calibration-leg):
   inbound and outbound legs, and about 3 km or more above ground (Cai et al. 2018). The height
   helps only as far as it keeps the aircraft out of cloud and rain.
2. **Use the candidates of `0_find_period.py`,** which pass the flight-level echo test. A few
   seconds of cloud are enough to break `cns_eldo_cai` (the old C2 has only six sweeps over the
   limit), so the test uses the largest count in any sweep, not an average.
3. **When you shift a window by hand, test it** with `0_find_period.py --check`. It prints the
   flight-level echo of the window with the other conditions. The script already tries every
   start minute, so it finds the clear stretches between clouds; the old C2 moved by 9 minutes
   becomes the new C2.
4. **Look at the echo near the aircraft too,** in HawkEye or soloiv: none within 5 km of the
   radar on the rays pointing to the sides (near horizontal). This also checks the files that
   the test could not read (`n/a` in `candidates.txt`).
5. **Prefer a short clean calibration leg to a long cloudy one.** Cai et al. (2018) suggest at
   least about 5 minutes (`0_find_period.py --window 5`).
6. **Round 1 confirms it.** `3_run_navcorr.sh` reads the count of every sweep from the
   `cns_eldo_cai` log. If any sweep has more than 500 points, it stops before the round is
   archived or added to the sums. It names the sweep with the most points:

   ```text
   Error: in 195 of 255 sweeps, cns_eldo_cai found more than 500
     in-situ points (largest: 1607, aft sweep at 09:41:36 UTC).
   ```

   This comes only after the soloiv work of round 1, so choose the calibration leg with tips 1–4
   first.

To check a case that was run before this check existed:

```bash
awk '/dVINSITU_npts/ && $4 > 500 {n++} END {print n+0, "sweeps over 500"}' \
    cases/<case>/archive/cns_eldo_cai1.log
```

A case with any such sweep, such as `20241008I1_C3`, has to be run again: after the bug is
fixed, or with another calibration leg.

## If no clear calibration leg is available

The fix belongs in `cns_eldo_cai`: either larger arrays, or a limit on how many points it
stores. Until that is released, you can build a local copy:

1. Change `(2,500)` to `(2,5000)` for `vi_dhor`, `vi_vdop` and `vi_vinsitu` on line 190 of
   `navigation/cns_eldo_cai.f`.
2. Rebuild it (user guide, [Section 3](user_guide.md#3-one-time-setup)).
3. Run with `CNS_INSITU_MAX=5000 ./3_run_navcorr.sh <case>`, so that the check allows the larger
   arrays.

A sweep holds at most about 1,650 points, so 5000 is ample. Note the change in your records:
`archive/versions.txt` marks the Airborne-Radar-QC checkout as having uncommitted changes, but
not what they are.

## Still open

With the larger arrays (in the repeated rounds above), the converged cfac of C3 differs from
that of C1 by up to 0.2° in angle, and by about 100 m in range delay and aircraft altitude:

| Converged sum | range delay fore / aft | altitude |
|---|---|---|
| C1 | −159 / −124 m | −99 m |
| C3 (arrays of 5000, repeated rounds) | −268 / −252 m | −198 m |

Why they differ is not yet understood. Until it is, compare cfac from more than one calibration
leg before you apply them to a whole flight.

## References

Cai, H., W.-C. Lee, M. M. Bell, C. A. Wolff, X. Tang, and F. Roux, 2018: A generalized navigation
correction method for airborne Doppler radar data. *J. Atmos. Oceanic Technol.*, **35**,
1999–2017, <https://doi.org/10.1175/JTECH-D-18-0028.1>.
