"""État du tableau de bord. Aucun texte de mission, chemin de projet ou avis."""
import json
import os
from pathlib import Path
import time
import uuid

STATE = Path(__file__).resolve().parents[2] / "Données/MiniAgents/etat"


class Signal:
    def __init__(self, kind, source, role=""):
        self.path = STATE / f"{kind}-{uuid.uuid4().hex}.json"
        self.data = dict(kind=kind, source=source, role=role, owner=os.getpid(), created=time.time())
        self.t0 = time.monotonic()

    def update(self, phase, **fields):
        if phase == "running":
            self.t0 = time.monotonic()
        self.data.update(phase=phase, stamp=time.time(), seconds=round(time.monotonic()-self.t0, 1), **fields)
        tmp = self.path.with_suffix(".tmp")
        try:
            STATE.mkdir(parents=True, exist_ok=True)
            tmp.write_text(json.dumps(self.data), encoding="ascii")
            for attempt in range(3):
                try:
                    tmp.replace(self.path)
                    break
                except PermissionError:
                    time.sleep(.015)
        except OSError:
            pass
        finally:
            try:
                tmp.unlink(missing_ok=True)
            except OSError:
                pass

    def close(self):
        try:
            self.path.unlink(missing_ok=True)
        except OSError:
            pass

    def finish(self, phase):
        self.update(phase)
        try:
            recent = sorted(STATE.glob("job-*.json"), key=lambda f: f.stat().st_mtime, reverse=True)
            done = 0
            for path in recent:
                try:
                    row = json.loads(path.read_bytes())
                    age = time.time() - row["stamp"]
                    if row["phase"] not in ("queued", "running"):
                        done += 1
                        if done > 32 or age > 86400:
                            path.unlink(missing_ok=True)
                    elif age > 86400:
                        path.unlink(missing_ok=True)
                except (ValueError, KeyError, TypeError, OSError):
                    continue
        except OSError:
            pass
