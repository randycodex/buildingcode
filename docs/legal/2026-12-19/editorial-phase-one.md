# Local editorial cleanup

The original reference is Git commit `4fb547b154b712aedc2696606e9511a95134a5ee`. The three pre-edit candidate sets identify 605, 27 and 296 records. Their section IDs are disjoint. The 202 records in [the hold list](editorial-remaining.tsv) remain excluded.

[The application register](editorial-applied.json) maps each section ID to its chapter HTML path, internal chapter ID, original heading and referenced local laws, in that order. These references are historical evidence for review. Their inclusion does not establish the applicability of any local law. No substantive corrections were applied.

The source changes remove only the selected editorial notes. The native resolver trims trailing whitespace and includes the following BC 2613 heading and its introductory amendment text in the search projection of record 5340. The same removed note from 5341 therefore also disappears from that overlapping projection. Both records are checked separately. The web search projection has no such overlap.

## Recheck from the repository root

```sh
python3 -B Tools/verify_editorial_phase_one.py --source-only
python3 -B -m unittest discover -s Tools -p 'test_editorial*.py'
npm --prefix permitext-sync-server run test:native-reader-integrity
npm --prefix permitext-sync-server run verify:deploy-content
python3 -B Tools/verify_editorial_phase_one.py
```

The final command also requires the locally generated web download package. The original baseline capture and staging commands target the unmodified checkout. Do not recapture the baseline after editing. The phase-one verifier reads the original Git blobs and checks exact reconstructed edits, the file inventory, all registered assets, native tables and images, search records, and the generated web records.

## Release hold

The local text passages were rebuilt. The checked-in semantic vectors do not match this corpus. The offline inventory found 926 missing unique inputs. Keep the semantic asset verification gate enabled. Regenerate missing embeddings under an authorized budget and verify the resulting vectors and manifest before release. No external embedding request was made in this pass.
