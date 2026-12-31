# Interaktivní kusovník (iBOM)

[InteractiveHtmlBom](https://github.com/openscopeproject/InteractiveHtmlBom) (MIT) generuje samostatné HTML přímo z EAGLE XML `.brd`. Umožňuje procházet součástky, najít jejich pozici na obou stranách DPS, zvýraznit spoje a označovat zakoupené/osazené součástky. KiCad ani EAGLE nejsou pro prohlížení potřeba.

## Windows

Nainstaluj Python 3.11 (včetně `py` launcheru), spusť z kořene repozitáře:

```powershell
.\build_ibom.bat
```

Skript vytvoří izolované prostředí `.venv-ibom`, nainstaluje závislosti a vygeneruje `output/ibom/index.html`. Otevři index nebo přímo HTML konkrétní desky v prohlížeči. HTML nepotřebuje internet.

## CLI a CI

V prostředí s nainstalovanými závislostmi:

```sh
python -m pip install -r requirements-ibom.txt
python tools/generate_ibom.py --list
python tools/generate_ibom.py --active-only
python tools/generate_ibom.py
```

Na Linuxu je potřeba funkční wxPython (typicky distribuční balíček `python3-wxgtk4.0` a `python3-jsonschema`, nebo vlastní prostředí s kompatibilní wxPython). Výstup je nezávislý na firmwaru. Složka `output/ibom` se neukládá do Gitu.

Workflow [Interactive BOM](.github/workflows/ibom.yml) běží při změně desky nebo nástrojů a ručně přes Actions → Interactive BOM → Run workflow. Výsledek je archiv `interactive-bom` v daném běhu, který obsahuje index a HTML desky.

### Volitelná publikace přes GitHub Pages

Pokud repozitář nepoužívá Pages pro jiný web, v **Settings → Pages → Build and deployment → Source** zvol **GitHub Actions**. V **Settings → Secrets and variables → Actions → Variables** vytvoř proměnnou `IBOM_PAGES` s hodnotou `true`. Poté spusť workflow na výchozí větvi. Publikace používá oficiální Pages Actions a nezasahuje do firmware CI. Bez této volby se jen vytváří artefakt, takže existující web nebude přepsán.

## Poznámky k osazování

HTML odpovídá zdrojovému `.brd`; nenahrazuje schéma, výrobní podklady ani kontrolu revize. Alternativní a neosazované součástky musí být zkontrolovány podle schématu (DNP není automaticky odvozeno z dokumentace). Pokud EAGLE obsahuje více stejnojmenných knihoven, generátor rozliší jejich URN v dočasné kopii; zdrojová deska se nemění. Starší binární EAGLE desku nejprve ulož jako XML v EAGLE 6 nebo novějším.

Automaticky se zpracují desky pod `hardware/` a jako **archivní reference** také `ExRam_v1` a `SBC_FD_v1` z archivu. V11-2-2 má alternativní RAM/ROM pozice: před osazením zkontroluj dokumentaci desky. Další desky (např. V12) se přidají automaticky, jakmile budou v `hardware/`.
