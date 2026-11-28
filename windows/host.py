"""Run the bundled studio on a loopback port allocated by Windows."""
import os
from pathlib import Path

from studio import StudioServer

root = Path(__file__).resolve().parent
jobs = Path(os.environ["LOCALAPPDATA"]) / "Cut36" / "Films"
os.environ["PATH"] = str(root / "media") + os.pathsep + os.environ["PATH"]
with StudioServer(root / "studio" / "run.py", jobs, port=0) as server:
    print(server.origin, flush=True)
    server.serve_forever()
