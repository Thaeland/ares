# Ares Experimental On-Device Local Runtime — Third-Party Licences & Provenance

This optional Android ARM64 (`arm64-v8a`) experimental debug build (`com.hermesagent.ares.localdebug`)
packages an on-device Hermes Python runtime and embedded `llama.cpp` JNI inference library.
No GGUF model weights are bundled in the APK or repository; the pinned model is downloaded
only after explicit user confirmation.

## Bundled Runtime Components

1. **Hermes Agent (local Android portability fork)**
   - Upstream base: `NousResearch/hermes-agent` commit `13bed071c448c7b2d63a89cc1db1eae2005aaf35`
   - Tested local fork branch/commit: `feat/ares-generation-speed` @ `de9a4a4936e3b32d5c32757630347ad2d8db3359`
     (atop `mobile-runtime/android-portability` @ `838c44a941ce2cbbfb93cb51265d9e40d0e4e585`;
     adds measured completed-response generation rates, the display-only live native counter bridge and
     connection-scoped `session.stats` on the standalone dashboard; the archive also ships Hermes's own
     MIT core locale catalogs `locales/<lang>.yaml`)
   - Licence: MIT (`third_party/licenses/hermes-agent-MIT.txt`)
   - Note: Not yet published upstream; commit is the verified local portability fork, not upstream `main`.

2. **llama.cpp (embedded Android ARM64 CPU NEON JNI library `libares_llama.so`)**
   - Source: `https://github.com/ggml-org/llama.cpp` @ `1579b02545274244eb159d204218d8dfab37baf0`
   - Licence: MIT (`third_party/licenses/llama.cpp-MIT.txt`)
   - Vendored components: `ggml` (MIT), `nlohmann/json` (MIT), `cpp-httplib` (MIT),
     `sheredom/subprocess.h` (Unlicense), `xxhash` (BSD-2-Clause), `sha1`/`sha256` (Public Domain),
     `rotate-bits` (MIT).

3. **Chaquopy & Embedded CPython 3.14.8**
   - Chaquopy Gradle plugin `17.2.0`: MIT (`third_party/licenses/chaquopy-MIT.txt`)
   - Embedded CPython `3.14.8`: PSF-2.0 (`https://docs.python.org/3/license.html`)

4. **Cross-Compiled Android ARM64 `cp314` Native Wheels**
   - `pydantic-core==2.50.1`: MIT
   - `jiter==0.17.0`: MIT
   - `psutil==8.0.0` (commit `380bd2b59c67b0e1b04bbf3a90b11744f4f96644`): BSD-3-Clause

5. **Weak-Copyleft (`MPL-2.0`) Python Packages in Locked Mobile Closure**
   The locked wheel closure (`android/local-runtime/requirements-hermes-mobile-android-314.lock`)
   includes the following unmodified `MPL-2.0` packages from PyPI:
   - `certifi==2026.10.19` (MPL-2.0) — https://github.com/certifi/python-certifi
   - `pathspec==1.1.1` (MPL-2.0) — https://github.com/cpburnz/python-pathspec
   - `tqdm==4.70.1` (MPL-2.0 AND MIT) — https://github.com/tqdm/tqdm
   Zero GPL or AGPL packages are included (`pillow-heif` and broken `resvg-py` are explicitly excluded).

## User-Downloaded Model Weights (Not Bundled in APK)

- **Qwen3-0.6B-Q8_0.gguf**
  - Repository: `https://huggingface.co/Qwen/Qwen3-0.6B-GGUF`
  - Pinned revision: `23749fefcc72300e3a2ad315e1317431b06b590a`
  - Size: `639,446,688` bytes
  - SHA-256: `9465e63a22add5354d9bb4b99e90117043c7124007664907259bd16d043bb031`
  - Licence: Apache-2.0 (`third_party/licenses/Apache-2.0.txt`)
