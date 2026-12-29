"""Fetch only allowlisted data files at pinned revisions. Verify each Hub object."""

import argparse
import hashlib
import json
import os
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from huggingface_hub import hf_hub_download

ROOT = Path.home() / "Library/Application Support/Swoop"
REPOS = {
    "gemma": (
        "lmstudio-community/gemma-4-26B-A4B-it-QAT-MLX-4bit",
        "aa5e2e50376f54254d503276ca2222ea8569b95e",
    ),
    "qwen": (
        "mlx-community/Qwen3.5-9B-MLX-4bit",
        "938d8919941c6e7efd3c7150eff7fe9d12afa631",
    ),
    "eou": (
        "FluidInference/parakeet-realtime-eou-120m-coreml",
        "40a23f4c0b333aa17ad8c0f2ea47ec2347f2f355",
    ),
    "parakeet-ultra": (
        "FluidInference/parakeet-ultra-coreml",
        "95eaa59a39d4394f047a4dc5cce480388a60d1b6",
    ),
    "cohere-nano": (
        "FluidInference/cohere-transcribe-2.0-nano-coreml",
        "e7abe35295a4d6e7cea3d8c81655f7223f10b31f",
    ),
    "kokoro": (
        "FluidInference/kokoro-82m-coreml",
        "2a6fab11d9a58509115c37b56a82a1b3357893b9",
    ),
    "campplus": (
        "FluidInference/campplus-coreml",
        "f316edbc70d9023a94aaf8965538aba4330dc28e",
    ),
}


def include(which, path):
    if ".." in Path(path).parts or path.startswith("/"):
        raise ValueError(path)
    if which in {"qwen", "gemma"}:
        return "/" not in path and path.endswith((".jinja", ".safetensors", ".json"))
    if which == "eou":
        return (path.startswith("160ms/") and ".mlmodelc/" in path) or path in {
            "vocab.json",
            "config.json",
            "tokenizer.model",
            "metadata.json",
            "160ms/vocab.json",
        }
    if which == "parakeet-ultra":
        return ".mlmodelc/" in path or path in {
            "config.json",
            "parakeet_vocab.json",
            "parakeet_v3_vocab.json",
        }
    if which == "cohere-nano":
        # The small version. The large one and the older ones stay behind.
        return path in {"q8/vocab.json", "q8/alignment_tokenizer.json"} or path.startswith(
            (
                "q8/cohere_encoder_v3.mlmodelc/",
                "q8/cohere_decoder_cache_external_v5_int8.mlmodelc/",
                "q8/cohere_cross_kv.mlmodelc/",
            )
        )
    if which == "campplus":
        # The older version of each model stays behind.
        return path.startswith(
            ("CamPlusPlus_v2.mlmodelc/", "CamPlusPreprocessor_v2.mlmodelc/")
        )
    if path.startswith("ANE/"):
        return path in {"ANE/vocab.json", "ANE/af_heart.bin"} or (
            ".mlmodelc/" in path
            and Path(path).parts[1]
            in {
                f"Kokoro{name}.mlmodelc"
                for name in (
                    "Albert",
                    "PostAlbert",
                    "Alignment",
                    "Prosody_v2",
                    "Noise_v2",
                    "Tail_v2",
                    "Vocoder",
                    "Vocoder_v2",
                )
            }
        )
    return path in {"g2p_vocab.json", "us_lexicon_cache.json"} or path.startswith(
        ("G2PEncoder.mlmodelc/", "G2PDecoder.mlmodelc/")
    )


def verify(path, entry):
    if not path.is_file() or path.stat().st_size != entry["size"]:
        return False
    lfs = entry.get("lfs")
    h = hashlib.sha256() if lfs else hashlib.sha1(f"blob {entry['size']}\0".encode())
    with path.open("rb") as source:
        for block in iter(lambda: source.read(4 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest() == (lfs["sha256"] if lfs else entry["blobId"])


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("model", choices=REPOS)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    repo, rev = REPOS[args.model]
    base = ROOT / "models" / args.model
    meta = json.loads(
        (
            Path(__file__).resolve().parents[1]
            / "Manifests"
            / (repo.split("/")[-1] + ".json")
        ).read_text()
    )
    assert meta["sha"] == rev
    entries = [i for i in meta["siblings"] if include(args.model, i["rfilename"])]
    assert entries
    print(repo, rev, len(entries), sum(e["size"] for e in entries), flush=True)

    def fetch(item):
        name = item["rfilename"]
        dest = (
            base.parent / "kokoro-82m-coreml"
            if args.model == "kokoro" and name.startswith("ANE/")
            else base
        )
        path = dest / name
        if not args.check and not verify(path, item):
            hf_hub_download(
                repo, filename=name, revision=rev, local_dir=dest, token=False
            )
        if not verify(path, item):
            raise RuntimeError("Integrity failure: " + name)
        print("verified", name, flush=True)

    with ThreadPoolExecutor(max_workers=4) as pool:
        list(pool.map(fetch, entries))
    print("Verified", repo, flush=True)


if __name__ == "__main__":
    os.umask(0o077)
    main()
