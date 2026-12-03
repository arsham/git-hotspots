# git-hotspots Linux archive

`git-hotspots` uses local Git history to help maintainers find files worth
investigating. Hotspots are prompts, not bug predictions or assessments of people.
Git with `--attr-source` support must be available on `PATH`. The archive is
built for the named Linux
architecture and runs locally without network access or telemetry by default.

After extracting the archive, change into its `git-hotspots-<version>-linux-<arch>`
directory and run:

```sh
./git-hotspots --version
./git-hotspots --help
./git-hotspots --repo /path/to/repository --limit 1 --format table
```

History comes from the sole local `main` or `master` branch. To choose another
existing local branch, run `git config --local git-hotspots.integrationBranch trunk`
inside the repository you want to analyse. Check the integration branch and
full commit pin in the report.

The executable can be copied to a directory on `PATH`. The archive also contains
`man/git-hotspots.1`, `share/git-hotspots/schemas/`, `LICENSE`, and
`THIRD_PARTY_NOTICES.md`. These paths describe the archive; a distribution package
may install them elsewhere. For a local manual page, run `man ./man/git-hotspots.1`
from the extracted directory.

In the archive, the [manual](man/git-hotspots.1) documents options and
limitations. Distribution packages may install it elsewhere; use
`man git-hotspots` after installation. The
[project repository](https://github.com/arsham/git-hotspots) is an optional
online entry point for source and further documentation.
