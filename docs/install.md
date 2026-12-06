# Install and verify a build

[Back to Android Game Ports](../README.md)

## Phone only

1. Sign into GitHub using the account that can access this private repository.
2. **GitHub Release:** download the named file ending in `.apk` under **Assets**. It does not need to be extracted.
3. **GitHub Actions:** pick the candidate artifact under **Artifacts**. This is a ZIP, not an installer. Extract it in your file manager, then open the APK inside. The matching `SHA256.txt` is in the same folder.
4. If Android asks for permission to install from your file manager, review the request and allow it for that app only if you trust the downloaded build. You can switch it back off afterward.
5. Wait for installation, then open the game. If the flashing-lights warning appears, choose the option you want before the original opening. You can tap the opening to skip it in builds that include tap-to-skip.

## If it won’t install or open

| Symptom | What to check |
| :--- | :--- |
| GitHub says the page is missing | Sign into the account with access. The repo is private. |
| APK won’t install | Make sure the download finished, you opened the extracted APK, and you have space in **internal storage** for both the download and installation. Test builds target **ARM64**. |
| Android says the existing app conflicts | Test builds may have a different app ID or signing key. Don’t uninstall an older copy or clear app data just to retry if you want to keep saves. Report the exact installer message and build. |
| It installs but closes | Note the build or run number, phone model, Android version, and the last screen or button you saw. A phone screenshot is useful even if you can’t get a crash log. This is different from ‘App not installed.’ |
| GitHub sent a ZIP | It is normal for Actions artifacts to be ZIPs. Extract the APK. A Release’s automatically generated **Source code** ZIP is not the game. |

## Optional: verify from a computer

```sh
python3 verify-apk.py /path/to/game.apk --sha256 YOUR_64_CHARACTER_RELEASE_DIGEST
bash install-apk.sh /path/to/game.apk YOUR_64_CHARACTER_RELEASE_DIGEST
```

Use the SHA-256 from the **same** release asset or from the matching artifact’s `SHA256.txt`, not a digest copied from an older build. The verifier checks the downloaded bytes and ARM64 contents. It doesn’t test gameplay. The install script requires Android Platform-Tools, one connected authorized device, and does not erase app data.
