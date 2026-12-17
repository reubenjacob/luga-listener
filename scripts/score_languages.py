"""Score JSONL language_probe results against FLEURS dev transcripts.

Usage: python3 scripts/score_languages.py .models/feasibility
refs.json maps short clip IDs (e.g. ml0) to [original filename, transcript].
For chunked input, use clip-00.wav, clip-01.wav and so on.
"""
import json
from pathlib import Path
import sys
import unicodedata


def normalize(text):
    return ''.join(c for c in unicodedata.normalize("NFC", text.casefold())
                   if unicodedata.category(c)[0] in "LMN")


def distance(reference, hypothesis):
    row = list(range(len(hypothesis)+1))
    for i, expected in enumerate(reference, 1):
        next_row = [i]
        for j, actual in enumerate(hypothesis, 1):
            next_row.append(min(next_row[-1]+1, row[j]+1,
                                row[j-1]+(actual != expected)))
        row = next_row
    return row[-1]


def main(folder):
    refs = json.loads((folder / "refs.json").read_text())
    print("run language clips audio_s decode_s CER")
    for file in sorted(folder.glob("*.jsonl")):
        rows = sorted(map(json.loads, file.read_text().splitlines()),
                      key=lambda r: r["file"])
        for lang in ("ml", "hi", "ta"):
            texts = {}
            seconds = decode = 0
            for row in rows:
                key = Path(row["file"]).stem.split("-")[0]
                if key.startswith(lang):
                    texts[key] = texts.get(key, "") + row["text"]
                    seconds += row["seconds"]
                    decode += row["decode"]
            if texts:
                errors = total = 0
                for key, text in texts.items():
                    ref = normalize(refs[key][1])
                    errors += distance(ref, normalize(text))
                    total += len(ref)
                print(file.stem, lang, len(texts), f"{seconds:.1f}",
                      f"{decode:.2f}", f"{errors/total:.1%}")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
