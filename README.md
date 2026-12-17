# falcoSENSE releases

Installer and updater scripts for falcoSENSE (Raspberry Pi and Windows). Release packages are attached to the Releases page.

**Raspberry Pi (64-bit Raspberry Pi OS)**
```
curl -fsSL https://raw.githubusercontent.com/Clusterspac3/falcosense-releases/main/get.sh | sudo bash
```

**Windows (PowerShell as Administrator)**
```
irm https://raw.githubusercontent.com/Clusterspac3/falcosense-releases/main/get.ps1 | iex
```

Running the same command again updates an existing install. Every download is verified against its SHA-256 checksum, and updates are signed and roll back automatically if the new version is unhealthy.
