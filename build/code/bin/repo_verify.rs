use pkgar::PackageFile;
use pkgar_keys::PublicKeyFile;
use std::{env, error::Error, path::Path};
use walkdir::WalkDir;

fn main() {
    if let Err(error) = run() {
        eprintln!("repo_verify: {error}");
        std::process::exit(1);
    }
}

fn run() -> Result<(), Box<dyn Error>> {
    let mut args = env::args_os().skip(1);
    let repo = args.next().ok_or("usage: repo_verify REPOSITORY PUBLIC_KEY")?;
    let public_key = args.next().ok_or("usage: repo_verify REPOSITORY PUBLIC_KEY")?;
    if args.next().is_some() {
        return Err("usage: repo_verify REPOSITORY PUBLIC_KEY".into());
    }

    let repo = Path::new(&repo);
    let public_key = Path::new(&public_key);
    if !repo.is_dir() {
        return Err(format!("repository directory is missing: {}", repo.display()).into());
    }

    let key = PublicKeyFile::open(public_key)?;
    let mut checked = 0usize;
    for entry in WalkDir::new(repo).follow_links(false) {
        let entry = entry?;
        if !entry.file_type().is_file()
            || entry.path().extension().is_none_or(|extension| extension != "pkgar")
        {
            continue;
        }

        // PackageFile::new validates the package header/authentication against the
        // repository key, using the same check as cookbook dependency installation.
        PackageFile::new(entry.path(), &key.pkey)
            .map_err(|error| format!("{}: {error}", entry.path().display()))?;
        checked += 1;
    }

    if checked == 0 {
        return Err(format!("repository contains no .pkgar packages: {}", repo.display()).into());
    }
    println!("verified {checked} package signatures");
    Ok(())
}
