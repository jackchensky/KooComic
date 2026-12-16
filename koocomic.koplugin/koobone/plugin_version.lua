return {
    version = "0.4.5.1",

    manifest_url = "https://jackchensky.github.io/KooComic/update.json",
    release_prefix = "https://github.com/jackchensky/KooComic/releases/download/",
    -- Trusted endpoints belong in the plugin, never in user settings or remote JSON.
    release_manifest_url = "https://github.com/jackchensky/KooComic/releases/latest/download/update.json",
    mirrors = {
        { id = "pages", label = "GitHub Pages", prefix = "https://jackchensky.github.io/KooComic/" },
    },
}
