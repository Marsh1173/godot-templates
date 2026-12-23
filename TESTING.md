# Testing Setup (GdUnit4)

This project uses **[GdUnit4](https://github.com/godot-gdunit-labs/gdUnit4)** for unit testing on **Godot 4.6**.

To keep the repository lightweight and the game modules easy to copy to other projects:
- The **GdUnit4 plugin** (`addons/gdUnit4/`) is **not committed** to Git (it is ignored by `/addons/**` in [.gitignore](.gitignore)).
- **Generated test reports** (`reports/`) are **not committed** to Git.
- **Unit tests** live in the top-level `tests/` folder and **are committed** to Git.
- `addons/gdUnit4/*`, `tests/*`, and `reports/*` are excluded from **exported builds** in `export_presets.cfg`.

---

## 1. Install GdUnit4 (Once per Machine)

Install **GdUnit4 v6.1.0+** (tested with **v6.2.0**) for Godot 4.6:

- **Option A — AssetLib (easiest):**
  1. Open the project in Godot 4.6 and switch to the **AssetLib** tab.
  2. Search for **GdUnit4** and install **`GdUnit4 - Unit Testing Framework`** (pick the listing with version **6.1.0+** / newest Godot version) into the default `addons/gdUnit4/` path.
- **Option B — Manual:**
  1. Download the latest compatible release zip from [GdUnit4 Releases](https://github.com/godot-gdunit-labs/gdUnit4/releases).
  2. Extract `addons/gdUnit4/` into the project root.

Then verify it is enabled:
- Go to **Project → Project Settings → Plugins** and ensure **gdUnit4** is enabled. You should see the **GdUnit** dock in the editor.

---

## 2. Directory Layout & Writing Tests

Keep tests under `tests/`, mirroring the module folders you are testing so production folders stay clean:

```text
tests/
├── lobby/
│   └── lobby_test.gd
└── utils/
    └── serialization/
        └── serializer_test.gd
```

Minimal test suite example:

```gdscript
class_name ExampleTest
extends GdUnitTestSuite

func test_basic() -> void:
	assert_int(2 + 2).is_equal(4)
```

---

## 3. Running Tests

### In the Godot Editor
- Right-click any test file or folder under `tests/` in the FileSystem dock and select **Run Tests** (or use the **GdUnit** dock).

### From the Command Line (Headless)
```bash
/usr/local/bin/godot-engine-4.6 --headless --path . -s res://addons/gdUnit4/bin/GdUnitCmdTool.gd -a tests -c --ignoreHeadlessMode
```

Notes:
- `--ignoreHeadlessMode` is required when running with `--headless` (UI/input-event tests still require a display/non-headless run).
- Replace `/usr/local/bin/godot-engine-4.6` with your local Godot 4.6 binary path if it differs.
- To run with a display via GdUnit4's wrapper script instead:
  ```bash
  ./addons/gdUnit4/runtest.sh --godot_binary /path/to/godot-4.6 -a tests -c
  ```

---

## 4. Export Preset Note

`export_presets.cfg` is gitignored. When creating or editing an export preset locally (**Project → Export → Resources → Filters to exclude files/folders**), keep:

```text
addons/gdUnit4/*, tests/*, reports/*
```

so test tooling, tests, and reports are not bundled into exported builds.
