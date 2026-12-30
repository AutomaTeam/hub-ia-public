"""Fenêtre autonome du Hub. L'interface reste sur le thread Tk."""
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from queue import Empty, Queue
import json
import sys
import threading
import time
import tkinter as tk
from tkinter import filedialog, messagebox, ttk

sys.path.insert(0, str(Path(__file__).resolve().parent))
import mini_agents as agents
import veille

C = json.loads((Path(__file__).resolve().parent.parent / "hub" / "couleurs.json").read_text(encoding="utf-8"))   # communes au Hub
BG, CARD, FIELD, TEXT, DIM, MINT, BLUE = (C[n] for n in ("Fond", "Carte", "Rail", "Texte", "Gris", "Menthe", "Glace"))
LABELS = {"plan": "Plan", "relecture": "Relecture", "tests": "Tests", "synthese": "Synthèse",
          "data": "JSON & lore", "doc": "Documentation", "refactor": "Refactor"}


def button(parent, text, cmd, accent=False):
    return tk.Button(parent, text=text, command=cmd, bg=MINT if accent else C["Relief"],
                     fg=BG if accent else TEXT, activebackground=BLUE, activeforeground=BG,
                     relief="flat", borderwidth=0, padx=14, pady=7, cursor="hand2", font=("Segoe UI", 10, "bold"))


def label(parent, text, size=10, color=TEXT, bold=False):
    return tk.Label(parent, text=text, font=("Segoe UI", size, "bold" if bold else "normal"),
                    bg=parent["bg"], fg=color, anchor="w")


def editor(parent, lines):
    return tk.Text(parent, bg=FIELD, fg=TEXT, insertbackground=MINT, selectbackground=C["MentheFonce"],
                   font=("Consolas", 11), relief="flat", wrap="word", height=lines, width=20, padx=12, pady=9,
                   undo=True, highlightcolor=BLUE, highlightbackground=C["Trait"], highlightthickness=1)


class Panel:
    def __init__(self, win):
        self.win = win
        win.title("Mini-agents CPU   ·   HUB IA")
        win.configure(bg=BG)
        win.geometry("1030x785")
        win.minsize(830, 665)
        icon = Path(__file__).resolve().parents[1] / "qwen-lanceur.ico"
        if icon.is_file():
            win.iconbitmap(str(icon))
        self.jobs, self.counter, self.events = {}, 0, Queue()
        self.pool = ThreadPoolExecutor(max_workers=2)
        self.watching = None
        self.watcher = None
        win.protocol("WM_DELETE_WINDOW", self.close)
        header = tk.Frame(win, bg=BG)
        header.pack(fill="x", padx=22, pady=(16,10))
        label(header, "Mini-agents", 19, TEXT, True).pack(side="left")
        label(header, f"LOCAL   /   Gros modèle si Qwen est libre   /   sinon 3B sur CPU, 2 × {agents.THREADS} threads max.", 10, MINT, True).pack(side="right")
        compose = tk.Frame(win, bg=CARD, padx=16, pady=12)
        compose.pack(fill="x", padx=22)
        row = tk.Frame(compose, bg=CARD)
        row.pack(fill="x")
        label(row, "Mission", 12, TEXT, True).pack(side="left")
        self.count = label(row, "0 / 3 600", color=DIM)
        self.count.pack(side="right")
        label(compose, "Décris le besoin ou colle un extrait de code. Les agents donnent un avis sans exécuter de commande.", 10, DIM).pack(fill="x", pady=(1,7))
        self.input = editor(compose, 5)
        self.input.pack(fill="x")
        self.input.bind("<KeyRelease>", self.update_count)
        self.input.bind("<Control-Return>", self.launch)
        controls = tk.Frame(compose, bg=CARD)
        controls.pack(fill="x", pady=(9,0))
        self.roles = {}
        choices = tk.Frame(controls, bg=CARD)
        choices.pack(side="left")
        for i, (role, name) in enumerate(LABELS.items()):
            var = self.roles[role] = tk.BooleanVar(value=role == "relecture")
            tk.Checkbutton(choices, text=name, variable=var, bg=CARD, fg=TEXT, selectcolor=FIELD,
                           activebackground=CARD, activeforeground=MINT, font=("Segoe UI",10),
                           cursor="hand2").grid(row=i//4, column=i%4, sticky="w", padx=(0,10))
        button(controls, "Lancer", self.launch, True).pack(side="right")
        button(controls, "Effacer", self.clear).pack(side="right", padx=8)
        watch = tk.Frame(win, bg=CARD, padx=16, pady=10)
        watch.pack(fill="x", padx=22, pady=(10,14))
        self.watch_button = button(watch, "Choisir un dossier", self.toggle_watch)
        self.watch_button.pack(side="right")
        self.watch_title = label(watch, "Veille du code   ·   inactive", 11, TEXT, True)
        self.watch_title.pack(fill="x")
        self.watch_info = label(watch, "Relit les prochains changements toutes les 30 s, tant que cette fenêtre reste ouverte.", 10, DIM)
        self.watch_info.pack(fill="x")
        body = tk.Frame(win, bg=BG)
        body.pack(fill="both", expand=True, padx=22, pady=(0,14))
        body.columnconfigure(1, weight=1)
        body.rowconfigure(1, weight=1)
        self.status = label(body, "Missions", 12, TEXT, True)
        self.status.grid(row=0, column=0, sticky="w", pady=(0,8))
        self.detail = label(body, "Résultat", 12, TEXT, True)
        self.detail.grid(row=0, column=1, sticky="w", padx=14, pady=(0,8))
        style = ttk.Style(win)
        style.theme_use("clam")
        style.configure("Treeview", background=CARD, fieldbackground=CARD, foreground=TEXT,
                        rowheight=34, font=("Segoe UI",10), borderwidth=0)
        style.map("Treeview", background=[("selected", C["MentheFond"])], foreground=[("selected", TEXT)])
        history = tk.Frame(body, bg=CARD)
        history.grid(row=1, column=0, sticky="nsew")
        self.list = ttk.Treeview(history, show="tree", selectmode="browse", height=4)
        self.list.column("#0", width=290, stretch=True)
        self.list.pack(side="left", fill="both", expand=True)
        queue_scroll = ttk.Scrollbar(history, orient="vertical", command=self.list.yview)
        queue_scroll.pack(side="right", fill="y")
        self.list.config(yscrollcommand=queue_scroll.set)
        self.list.bind("<<TreeviewSelect>>", self.show)
        self.list.tag_configure("Terminé", foreground=MINT)
        self.list.tag_configure("Erreur", foreground=C["Corail"])
        self.output = editor(body, 5)
        self.output.grid(row=1, column=1, sticky="nsew", padx=(14,0))
        scroll = ttk.Scrollbar(body, orient="vertical", command=self.output.yview)
        scroll.grid(row=1, column=2, sticky="ns")
        self.output.config(yscrollcommand=scroll.set)
        bar = tk.Frame(body, bg=BG)
        bar.grid(row=2, column=0, columnspan=3, sticky="ew", pady=(10,0))
        button(bar, "Annuler la sélection", self.cancel).pack(side="left")
        button(bar, "Copier l’avis", self.copy).pack(side="right")
        label(bar, "Historique en mémoire uniquement", 9, DIM).pack(side="right", padx=12)
        self.show()
        self.input.focus_set()
        win.after(150, self.poll)

    def clear(self):
        self.input.delete("1.0", "end")
        self.update_count()

    def update_count(self, event=None):
        n = len(self.input.get("1.0", "end-1c"))
        self.count.config(text=f"{n} / 3 600", fg=DIM if n <= agents.LIMIT else C["Corail"])

    def launch(self, event=None):
        text = self.input.get("1.0", "end-1c").strip()
        try:
            agents.validate(text)
            roles = [r for r, v in self.roles.items() if v.get()]
            if not roles:
                raise ValueError("Choisis au moins un rôle.")
            if self.pending() + len(roles) > 12:
                raise ValueError("La file est pleine. Attends la fin d’une mission.")
            for i, role in enumerate(roles):
                self.submit(role, text, select=i == 0)
        except ValueError as exc:
            messagebox.showwarning("Mission", str(exc), parent=self.win)
        return "break"

    def pending(self):
        return sum(not j["done"] for j in self.jobs.values())

    def submit(self, role, text, watch=None, select=False):
        self.counter += 1
        key = str(self.counter)
        cancel = threading.Event()
        signal = agents.Signal("job", "watch" if watch else "manual", role)
        signal.update("queued")
        self.jobs[key] = dict(role=role, text=text, watch=watch, cancel=cancel, done=False,
                              state="En attente", answer="", start=None)
        if len(self.jobs) > 80:
            old = next(k for k, j in self.jobs.items() if j["done"])
            self.list.delete(old)
            del self.jobs[old]
        self.list.insert("", 0, iid=key)
        self.refresh(key)
        if select or not self.list.selection():
            self.list.selection_set(key)
            self.list.see(key)

        def worker():
            try:
                result = agents.run(role, text, cancel, lambda: self.events.put(("start", key)), signal)
                self.events.put(("end", key, "Terminé", result["avis"], result["secondes"]))
            except agents.Deferred:
                watch.retry = True
                self.events.put(("end", key, "Annulé", "Priorité au PC. Reprise automatique prévue.", None))
            except Exception as exc:
                self.events.put(("end", key, "Annulé" if cancel.is_set() else "Erreur", str(exc), None))
        job = self.pool.submit(worker)
        job.add_done_callback(lambda future: signal.finish("cancelled") if future.cancelled() else None)

    def refresh(self, key):
        j = self.jobs[key]
        title = "Veille" if j["watch"] else LABELS[j["role"]]
        elapsed = j.get("seconds") if j["done"] else (int(time.monotonic()-j["start"]) if j["start"] else None)
        suffix = f"  {elapsed} s" if elapsed is not None else ""
        self.list.item(key, text=f"#{key}   {title}   ·   {j['state']}{suffix}", tags=(j["state"],))
        self.status.config(text=f"Missions   ·   {self.pending()} en cours ou en attente" if self.pending() else "Missions")

    def selected(self):
        sel = self.list.selection()
        return self.jobs.get(sel[0]) if sel else None

    def show(self, event=None):
        j = self.selected()
        self.detail.config(text=("Avis   ·   " + j["state"]) if j else "Résultat")
        text = "Sélectionne une mission pour lire son avis."
        if j:
            text = (j["answer"] or j["state"] + "…") + "\n\n── Mission ──\n" + j["text"]
        self.output.config(state="normal")
        self.output.delete("1.0", "end")
        self.output.insert("1.0", text)
        self.output.config(state="disabled")

    def cancel(self):
        j = self.selected()
        if j and not j["done"]:
            j["cancel"].set()
            j["state"] = "Annulation"
            self.refresh(self.list.selection()[0])
            self.show()

    def copy(self):
        j = self.selected()
        if j and j["state"] == "Terminé":
            self.win.clipboard_clear()
            self.win.clipboard_append(j["answer"])
            self.detail.config(text="Avis copié")

    def toggle_watch(self):
        if self.watching:
            self.stop_watch()
            return
        directory = filedialog.askdirectory(parent=self.win, title="Projet local à surveiller", mustexist=True)
        if not directory:
            return
        self.start_watch(Path(directory))

    def start_watch(self, root):
        stop = self.watching = threading.Event()
        self.watch_signal = agents.Signal("monitor", "watch")
        self.watch_signal.update("indexing")
        self.watch_button.config(text="Arrêter la veille")
        self.watch_title.config(text="Veille   ·   " + str(root)[-54:], fg=MINT)
        self.watch_info.config(text="Inventaire des sources en cours…")
        def scan():
            before = None
            while not stop.is_set():
                try:
                    if agents.defer_background():
                        self.events.put(("deferred", stop, len(before or {}), 0))
                        stop.wait(12)
                        continue
                    after, skipped = veille.snapshot(root, before or {}, stop)
                    if stop.is_set():
                        return
                    change = veille.changes(before, after) if before is not None else None
                    if change and agents.qwen_busy():
                        self.events.put(("deferred", stop, len(after), skipped))
                        if stop.wait(12):
                            return
                        # Repartir du dernier état relu pour regrouper les sauvegardes.
                        continue
                    ready = threading.Event()
                    self.events.put(("scan", stop, len(after), skipped, change, ready))
                    while not ready.wait(0.5):
                        if stop.is_set():
                            return
                    if not getattr(ready, "retry", False):
                        before = after
                except Exception as exc:
                    self.events.put(("error", stop, str(exc)))
                    return
                stop.wait(30)
        self.watcher = threading.Thread(target=scan, daemon=True)
        self.watcher.start()

    def stop_watch(self, info="Veille arrêtée. Choisis un dossier pour la relancer."):
        self.watching.set()
        self.watch_signal.close()
        for j in self.jobs.values():
            if j["watch"] and not j["done"]:
                j["cancel"].set()
        self.watching = None
        self.watch_button.config(text="Choisir un dossier")
        self.watch_title.config(text="Veille du code   ·   inactive", fg=TEXT)
        self.watch_info.config(text=info)

    def poll(self):
        while True:
            try:
                kind, key, *data = self.events.get_nowait()
            except Empty:
                break
            if kind in ("scan", "error", "deferred"):
                if key is not self.watching:
                    continue
                if kind == "error":
                    self.stop_watch(data[0])
                    continue
                if kind == "deferred":
                    self.watch_signal.update("deferred", files=data[0], ignored=data[1])
                    self.watch_info.config(text="Priorité au PC   ·   Relecture différée par le gestionnaire.")
                    continue
                count, skipped, change, ready = data
                self.watch_signal.update("watching", files=count, ignored=skipped)
                info = f"{time.strftime('%H:%M:%S')}   ·   {count} fichier{'s' if count != 1 else ''} suivi{'s' if count != 1 else ''}"
                if skipped:
                    info += f"   ·   {skipped} hors limites"
                if change:
                    self.submit("relecture", change[1], watch=ready)
                    info += f"   ·   #{self.counter}   " + change[0][-32:]
                else:
                    ready.set()
                    info += "   ·   En veille"
                self.watch_info.config(text=info)
                continue
            j = self.jobs[key]
            if kind == "start":
                j.update(start=time.monotonic(), state="Calcul")
            else:
                j.update(done=True, state=data[0], answer=data[1], seconds=data[2])
                if j["watch"]:
                    j["watch"].set()
            self.refresh(key)
            if self.selected() is j:
                self.show()
        for key, j in self.jobs.items():
            if j["start"] and not j["done"]:
                self.refresh(key)
        self.win.after(250, self.poll)

    def close(self):
        if self.watching:
            self.stop_watch()
        for job in self.jobs.values():
            job["cancel"].set()
        self.pool.shutdown(wait=False, cancel_futures=True)
        self.win.destroy()


if __name__ == "__main__":
    win = tk.Tk()
    if not agents.available():
        win.withdraw()
        messagebox.showerror("Mini-agents", "Installe Qwen2.5 Coder 3B Q4_K_M et llama-completion dans le Hub.", parent=win)
        win.destroy()
    else:
        Panel(win)
        win.mainloop()
