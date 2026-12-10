# Isolated local Timeline build

Timeline is included in ProCue 0.8.0. See [Timeline mode](TIMELINE.md) for operator instructions. This optional separate app remains available for isolated development experiments.

Build with `bash Scripts/build-timeline-preview.sh`, then open `build/ProCue Timeline Preview.app`. This builds both Mac architectures and signs the local app. It does not create a release, upload to GitHub, or change the public update feed.

The preview has a separate app identity, preferences, and recovery folder (`~/Library/Application Support/ProCue Timeline Preview/`). The released `/Applications/ProCue.app` remains installed. Update checks are disabled in the preview. Use **Save As** to keep experiments in a separate show file.

