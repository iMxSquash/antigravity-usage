use std::cmp::Reverse;
use std::collections::HashSet;
use std::ffi::OsString;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::SystemTime;

use serde::Serialize;

#[cfg(windows)]
const EXE: &str = "antigravity.exe";
#[cfg(not(windows))]
const EXE: &str = "antigravity";

/// File names to look for in each `PATH` directory, in order.
#[cfg(windows)]
const PATH_NAMES: &[&str] = &[EXE, "antigravity.cmd"];
#[cfg(not(windows))]
const PATH_NAMES: &[&str] = &[EXE];

#[cfg(windows)]
const SYSTEM_BIN_DIRECTORIES: &[&str] = &[];
#[cfg(not(windows))]
const SYSTEM_BIN_DIRECTORIES: &[&str] = &["/usr/local/bin", "/usr/bin"];

const INSTALL_MARKER: &str = ".install-complete.json";

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CliNotFound {
    /// Every path that was checked, in search order.
    pub searched_paths: Vec<String>,
}

/// Finds the Antigravity CLI. A desktop app may not inherit the shell `PATH`, so known locations are
/// probed first.
pub struct CliLocator {
    pub override_path: Option<String>,
    pub home: PathBuf,
    pub path_var: Option<OsString>,
}

impl CliLocator {
    pub fn locate(&self) -> Result<PathBuf, CliNotFound> {
        let candidates = self.candidate_paths();
        match candidates.iter().find(|path| is_executable(path)) {
            Some(found) => Ok(found.clone()),
            None => Err(CliNotFound {
                searched_paths: candidates
                    .iter()
                    .map(|path| path.to_string_lossy().into_owned())
                    .collect(),
            }),
        }
    }

    /// A user override is the only candidate, so a typo fails loudly instead of silently using another
    /// binary.
    pub fn candidate_paths(&self) -> Vec<PathBuf> {
        let override_path = self.override_path.as_deref().unwrap_or_default().trim();
        if !override_path.is_empty() {
            return vec![self.expand_tilde(override_path)];
        }

        let mut paths = self.t3_install_paths();
        // Install paths confirmed on real machines in issue #7.
        let reported_paths: Vec<PathBuf> = Vec::new();
        paths.extend(reported_paths);
        paths.push(self.home.join(".local").join("bin").join(EXE));
        paths.extend(
            SYSTEM_BIN_DIRECTORIES
                .iter()
                .map(|directory| Path::new(directory).join(EXE)),
        );
        paths.extend(self.path_var_paths());

        let mut seen = HashSet::new();
        paths.retain(|path| seen.insert(path.clone()));
        paths
    }

    fn expand_tilde(&self, path: &str) -> PathBuf {
        match path.strip_prefix("~/").or_else(|| path.strip_prefix("~\\")) {
            // Joining a rest that starts with a separator would drop the home directory.
            Some(rest) => self.home.join(rest.trim_start_matches(['/', '\\'])),
            None => PathBuf::from(path),
        }
    }

    /// T3 keeps one folder per release under `<platform>/versions/<release>`; only completed installs
    /// count, newest first.
    fn t3_install_paths(&self) -> Vec<PathBuf> {
        let root = self.home.join(".t3").join("tools").join("antigravity-acp");
        let mut installs: Vec<(SystemTime, PathBuf)> = subpaths(&root)
            .iter()
            .flat_map(|platform| subpaths(&platform.join("versions")))
            .filter_map(|release| {
                let marker = fs::metadata(release.join(INSTALL_MARKER)).ok()?;
                Some((marker.modified().ok()?, release.join(EXE)))
            })
            .collect();
        installs.sort_by_key(|(installed_at, _)| Reverse(*installed_at));
        installs.into_iter().map(|(_, path)| path).collect()
    }

    fn path_var_paths(&self) -> Vec<PathBuf> {
        let path_var = self.path_var.as_deref().unwrap_or_default();
        std::env::split_paths(path_var)
            // An empty entry would resolve to the current directory and run whatever sits there.
            .filter(|directory| !directory.as_os_str().is_empty())
            .flat_map(|directory| PATH_NAMES.iter().map(move |name| directory.join(name)))
            .collect()
    }
}

/// The path with the home directory shown as `~`, the form `candidate_paths` accepts back.
pub fn abbreviate_home(path: &Path, home: &Path) -> String {
    match path.strip_prefix(home) {
        Ok(rest) if !home.as_os_str().is_empty() => Path::new("~").join(rest),
        _ => path.to_path_buf(),
    }
    .to_string_lossy()
    .into_owned()
}

/// Lists a directory; one that cannot be read counts as empty.
fn subpaths(directory: &Path) -> Vec<PathBuf> {
    fs::read_dir(directory)
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .collect()
}

#[cfg(unix)]
fn is_executable(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    fs::metadata(path)
        .is_ok_and(|metadata| metadata.is_file() && metadata.permissions().mode() & 0o111 != 0)
}

#[cfg(windows)]
fn is_executable(path: &Path) -> bool {
    path.is_file()
        && path.extension().is_some_and(|extension| {
            extension.eq_ignore_ascii_case("exe") || extension.eq_ignore_ascii_case("cmd")
        })
}

#[cfg(test)]
mod tests {
    use std::fs::File;
    use std::time::Duration;

    use tempfile::TempDir;

    use super::super::fixtures::write_executable;
    use super::*;

    #[cfg(windows)]
    const PLATFORM: &str = "win32-x64";
    #[cfg(not(windows))]
    const PLATFORM: &str = "linux-x64";

    fn locator(home: &TempDir) -> CliLocator {
        CliLocator {
            override_path: None,
            home: home.path().to_path_buf(),
            path_var: None,
        }
    }

    fn add_executable(directory: &Path) -> PathBuf {
        let path = directory.join(EXE);
        write_executable(&path, "#!/bin/sh\n");
        path
    }

    fn release(home: &TempDir, name: &str) -> PathBuf {
        home.path()
            .join(".t3")
            .join("tools")
            .join("antigravity-acp")
            .join(PLATFORM)
            .join("versions")
            .join(name)
    }

    fn add_t3_install(home: &TempDir, name: &str, installed_at: u64) -> PathBuf {
        let directory = release(home, name);
        let executable = add_executable(&directory);
        File::create(directory.join(INSTALL_MARKER))
            .unwrap()
            .set_modified(SystemTime::UNIX_EPOCH + Duration::from_secs(installed_at))
            .unwrap();
        executable
    }

    #[test]
    fn prefers_newest_completed_install() {
        let home = TempDir::new().unwrap();
        let old = add_t3_install(&home, "old", 1_000);
        let newest = add_t3_install(&home, "new", 2_000);
        add_executable(&release(&home, "partial"));

        assert_eq!(locator(&home).locate(), Ok(newest.clone()));
        assert_eq!(locator(&home).candidate_paths()[..2], [newest, old]);
    }

    #[test]
    fn uses_override_first() {
        let home = TempDir::new().unwrap();
        let custom = add_executable(&home.path().join("custom"));
        add_t3_install(&home, "v1", 1_000);

        let locator = CliLocator {
            override_path: Some(custom.to_string_lossy().into_owned()),
            ..locator(&home)
        };

        assert_eq!(locator.locate(), Ok(custom));
    }

    #[test]
    fn invalid_override_does_not_fall_back() {
        let home = TempDir::new().unwrap();
        add_t3_install(&home, "v1", 1_000);
        let typo = home.path().join("typo").join(EXE);
        let typo = typo.to_string_lossy().into_owned();

        let locator = CliLocator {
            override_path: Some(typo.clone()),
            ..locator(&home)
        };

        assert_eq!(
            locator.locate(),
            Err(CliNotFound {
                searched_paths: vec![typo]
            })
        );
    }

    #[test]
    fn expands_tilde_and_trims_override() {
        let home = TempDir::new().unwrap();
        for path in ["~/custom", "~\\custom", "  ~/custom\n", "~//custom"] {
            let locator = CliLocator {
                override_path: Some(path.into()),
                ..locator(&home)
            };
            assert_eq!(
                locator.candidate_paths(),
                [home.path().join("custom")],
                "{path:?}"
            );
        }
    }

    #[test]
    fn blank_override_is_ignored() {
        let home = TempDir::new().unwrap();
        let blank = CliLocator {
            override_path: Some("  ".into()),
            ..locator(&home)
        };

        assert_eq!(blank.candidate_paths(), locator(&home).candidate_paths());
    }

    #[test]
    fn falls_back_to_local_bin() {
        let home = TempDir::new().unwrap();
        let local = add_executable(&home.path().join(".local").join("bin"));

        assert_eq!(locator(&home).locate(), Ok(local));
    }

    #[test]
    fn searches_path_dirs() {
        let home = TempDir::new().unwrap();
        let directory = TempDir::new().unwrap();
        let executable = add_executable(directory.path());

        let locator = CliLocator {
            path_var: Some(directory.path().into()),
            ..locator(&home)
        };

        // Not `locate()` alone: a CLI installed on the test machine would come first.
        assert!(locator.candidate_paths().contains(&executable));
        assert!(locator.locate().is_ok());
    }

    #[test]
    fn orders_path_dirs_last_without_duplicates_or_empty_entries() {
        let home = TempDir::new().unwrap();
        let local_bin = home.path().join(".local").join("bin");
        let tools = home.path().join("tools");
        let path_var = std::env::join_paths([&tools, &PathBuf::new(), &local_bin, &tools]).unwrap();

        let locator = CliLocator {
            path_var: Some(path_var),
            ..locator(&home)
        };

        #[cfg(windows)]
        let expected = [
            local_bin.join("antigravity.exe"),
            tools.join("antigravity.exe"),
            tools.join("antigravity.cmd"),
            local_bin.join("antigravity.cmd"),
        ];
        #[cfg(not(windows))]
        let expected = [
            local_bin.join("antigravity"),
            PathBuf::from("/usr/local/bin/antigravity"),
            PathBuf::from("/usr/bin/antigravity"),
            tools.join("antigravity"),
        ];
        assert_eq!(locator.candidate_paths(), expected);
    }

    #[cfg(unix)]
    #[test]
    fn skips_files_that_are_not_executable() {
        let home = TempDir::new().unwrap();
        let plain = home.path().join(EXE);
        fs::write(&plain, "").unwrap();

        assert!(!is_executable(&plain));
        assert!(!is_executable(home.path()));
    }

    #[test]
    fn reports_searched_paths() {
        let home = TempDir::new().unwrap();
        let locator = locator(&home);
        let searched_paths = locator
            .candidate_paths()
            .iter()
            .map(|path| path.to_string_lossy().into_owned())
            .collect();

        assert_eq!(locator.locate(), Err(CliNotFound { searched_paths }));
    }

    #[test]
    fn abbreviates_only_paths_inside_home() {
        let home = Path::new("/home/me");
        let inside = Path::new("~").join("bin").join("antigravity");
        assert_eq!(
            abbreviate_home(Path::new("/home/me/bin/antigravity"), home),
            inside.to_string_lossy()
        );
        assert_eq!(
            abbreviate_home(Path::new("/home/meg/antigravity"), home),
            "/home/meg/antigravity"
        );
    }
}
