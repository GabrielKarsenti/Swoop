"""Exercise MLX image reading and pointing on generated UI only."""

import base64
import io
import json
import subprocess
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

base = Path.home() / "Library/Application Support/Swoop"
frame = Image.new("RGB", (900, 480), "white")
draw = ImageDraw.Draw(frame)
font = ImageFont.truetype("/System/Library/Fonts/Helvetica.ttc", size=36)
draw.text((70, 65), "ORBIT 42", font=font, fill="black")
for x, label in [(75, "Previous"), (600, "Next")]:
    draw.rounded_rectangle((x, 275, x + 225, 355), 16, fill="#135FCA")
    draw.text((x + 112, 315), label, font=font, anchor="mm", fill="white")
out = io.BytesIO()
frame.save(out, "PNG")
img = base64.b64encode(out.getvalue()).decode()
cmd = [
    "Tools/confined",
    base / "runtime/bin/python",
    "-IB",
    Path.cwd() / "Resources/infer.py",
    base / "models/qwen",
]
with subprocess.Popen(
    cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True
) as proc:
    for op, query in [
        ("ask", "Read the heading at the top of this screenshot, exactly."),
        ("point", "Show the Next button"),
        ("point", "Where is Previous?"),
    ]:
        proc.stdin.write(json.dumps({"op": op, "text": query, "image": img}) + "\n")
        proc.stdin.flush()
        response = json.loads(proc.stdout.readline())
        print(query, response, flush=True)
        if op == "ask":
            assert "ORBIT 42" in response.get("text", "").upper()
        else:
            x, y = response["point"]
            assert 573 <= y <= 740
            assert (666 <= x <= 917) if "Next" in query else (83 <= x <= 334)
    proc.stdin.close()
