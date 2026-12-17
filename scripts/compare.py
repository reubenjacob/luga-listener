"""Align two session.json transcripts, using the first as reference."""
import json
import statistics
import sys
from pathlib import Path


def words(path):
    result = []
    for cue in json.loads(Path(path).read_text(encoding="utf8"))["captions"]:
        tokens = cue.get("words") or [{"word": cue["text"]}]
        for token in tokens:
            for part in token["word"].casefold().split():
                value = "".join(c for c in part if c.isalnum())
                if value:
                    result.append((value, token.get("startTime")))
    return result


def compare(reference, hypothesis):
    if not reference:
        raise ValueError("empty reference")
    # Keep only two rows of edit costs and one byte per backtracking step.
    row = list(range(len(hypothesis) + 1))
    steps = []
    for i, (word, _) in enumerate(reference, 1):
        prev, row = row, [i]
        trace = bytearray()
        for j, (other, _) in enumerate(hypothesis, 1):
            costs = (prev[j-1] + (word != other), prev[j]+1, row[-1]+1)
            row.append(min(costs))
            trace.append(costs.index(row[-1]))
        steps.append(trace)
    i, j = len(reference), len(hypothesis)
    errors = []
    while i and j:
        step = steps[i-1][j-1]
        if step == 0:
            a, t = reference[i-1]
            b, u = hypothesis[j-1]
            if a == b and t is not None and u is not None:
                errors.append(abs(t-u))
        i -= step != 2
        j -= step != 1
    return dict(word_error_rate=row[-1]/len(reference), timed_matches=len(errors),
                mean_start_error_seconds=statistics.mean(errors) if errors else None)


if __name__ == "__main__":
    print(json.dumps(compare(words(sys.argv[1]), words(sys.argv[2]))))
