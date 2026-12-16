# Phase 7 — Part 4: repository and software supply-chain review

## Scope and method

Reviewed the Phase 7 branch tree, repository metadata, current ignore rules, dependency manifest, Firebase configuration placeholder, setup scripts, and commit history through the GitHub repository interface.

This is a source/repository configuration review. It is not a full secret scan of every historical blob, a malware scan, a dependency vulnerability audit, or a GitHub organization-policy audit.

## Findings and changes

### 1. Financial export files in Git working trees

Finding:
- The app now emits encrypted financial exports with `.lpbackup` and `.lparchive` extensions.
- The previous `.gitignore` did not explicitly exclude these new export extensions. Although the exports are encrypted, they remain sensitive financial data and should not be committed.

Remediation:
- Added `*.lpbackup` and `*.lparchive` to `.gitignore`.
- This prevents future untracked exports from being added by ordinary Git workflows. It does not remove a file already tracked or erase files from previous commits.

### 2. Dependency reproducibility

Finding:
- `pubspec.yaml` declares direct dependencies using version ranges.
- No `pubspec.lock` is tracked in the inspected branch tree.
- Without a lockfile, two clean dependency resolutions may select different compatible transitive versions, reducing build reproducibility and making later vulnerability review harder.

Decision:
- Do not fabricate a lockfile or run package resolution without the agreed Flutter environment.
- Generate and commit the real `pubspec.lock` using the project's supported Flutter/Dart toolchain during the advanced verification checkpoint. Review the resolved dependency graph before release.
- Keep package upgrades deliberate; do not blindly upgrade dependencies during security remediation.

### 3. Firebase configuration and credentials

Observed:
- `lib/firebase/firebase_options.dart` currently contains only a placeholder that throws until FlutterFire configuration is completed.
- The setup script generates Firebase options for the approved Android application ID.
- The ignore file excludes Android `google-services.json`, iOS `GoogleService-Info.plist`, signing files, environment files, private key/certificate formats, service-account JSON patterns, local databases, and backups.

Important distinction:
- Firebase client configuration values (such as project/app identifiers and client API keys) are not equivalent to service-account private keys. They can be present in client applications; security must come from correctly configured Authentication, Firestore Rules, App Check, and API restrictions where applicable.
- Never commit service-account private keys, signing keys, OAuth client secrets, access tokens, or production credentials.
- The placeholder file is tracked intentionally. A generated FlutterFire options file should be reviewed before committing, but should not be misrepresented as a server secret.

### 4. Tracked tree and historical review limitations

Observed:
- The initial source-import commit contains 71 tracked files.
- No filenames matching common secret/config/private-key/database/export patterns were present in that initial tree.
- The current Phase 7 branch contains 101 tracked files and no committed `pubspec.lock` or `.github/workflows/*` CI workflow.
- Targeted repository code searches for common private-key headers, Firebase API-key prefix, service-account private-key fields, and common credential labels returned no matches on the searchable default-branch code.

Limitations:
- GitHub code search used here searches the default branch and does not prove that earlier commits or the Phase 7 branch history are clean.
- The GitHub integration did not expose Secret Scanning or Dependabot alert endpoints for this repository. Therefore no claim is made that GitHub Secret Scanning or dependency alerts are enabled, clean, or even available on the current plan/settings.
- A complete history scan requires a local clone and an approved secret scanner at the verification checkpoint. If any real credential is found, revoke/rotate it first; deleting the file in a later commit does not invalidate a leaked credential or erase its historical copies.

### 5. Commit authenticity and branch protection

Observed:
- The 363 commits visible in the Phase 7 branch history were reported by GitHub as unsigned (`verified: false`, reason `unsigned`).
- The repository is private and `main` is the default branch.
- The integration could not read branch-protection settings (GitHub returned an access-denied response). Therefore branch protection, required reviews, required status checks, and force-push restrictions are unverified.
- No GitHub Actions workflow files were present in the inspected branch tree.

Recommendations for owner review:
1. Enable signed commits for future work where practical, and verify signatures in GitHub before relying on commit authorship. Historical unsigned commits will remain unsigned.
2. Review repository Settings → Branches / Rulesets and protect `main`: require pull requests, block force pushes and deletion, and require appropriate checks/reviews when CI is introduced.
3. Keep the Phase 7 branch isolated. Do not merge it into `main` without explicit approval.
4. Consider Dependabot alerts and dependency review only after confirming availability and settings in the GitHub account; do not assume they are active.

No repository settings, access roles, branch protection, Actions permissions, or GitHub security features were changed in this part.

## Part 4 completion checklist

- [x] Reviewed the current tracked tree and initial source-import tree for sensitive-looking filenames.
- [x] Reviewed ignore coverage for Firebase configuration, signing material, private keys, databases, backups, and newly encrypted export formats.
- [x] Added encrypted financial export extensions to `.gitignore`.
- [x] Reviewed dependency manifest and identified missing lockfile as a reproducibility/release gate.
- [x] Reviewed the tracked Firebase options placeholder and setup scripts.
- [x] Inspected the visible Phase 7 branch history: 359 commits, all reported unsigned.
- [x] Recorded missing CI workflow and unverified branch-protection / GitHub security-feature status.
- [ ] Full historical secret scan and credential rotation assessment — deferred to the local-clone verification checkpoint.
- [ ] Dependency resolution, lockfile generation, and vulnerability audit — deferred until Flutter/Dart environment is prepared.
- [ ] Configure signed commits, branch protection, Dependabot, and CI — owner decision/settings review required; no account/repository policy was changed.
- [ ] Flutter tests/analyze/build — still deferred to the agreed advanced verification checkpoint.

## Security conclusion

The repository ignore coverage has been improved for encrypted exports, and several supply-chain gaps are now documented. No exposed credential was confirmed by this limited review, but a full historical secret scan was not performed. Dependency versions are not yet locked, commit signatures are absent in the inspected history, and branch protection/security alert settings could not be verified. These remain open release gates.


## Part 4 verification addendum

A follow-up check against the current branch tip (`8a32263a4e1820ca2bf75eacec0849716d60849a`) confirmed:

- The current recursive Git tree contains 101 tracked files. The original source-import commit tree contains 71 tracked files.
- The current tree contains no `.github/workflows/*`, `pubspec.lock`, generated Firebase client configuration, signing key/certificate file, service-account JSON file, committed local database, or exported backup file. Source files whose names contain the word "backup" are application code, not user backup artifacts.
- The current `.gitignore` explicitly excludes `*.lpbackup` and `*.lparchive`, along with common local Firebase configuration, signing materials, private-key formats, local databases, and backups.
- The Phase 7 branch history currently contains 363 commits. GitHub reports all 363 commits as unsigned (`verified: false`). This describes signature metadata only; it is not evidence that the commits were malicious or that their content was compromised.
- Eight targeted code searches (private-key header, `private_key`, Firebase client-key prefix, common GitHub token prefixes, generic password assignment, `client_secret`, and service-account marker) returned no matches in GitHub code search. **Important:** this search endpoint searches the repository's default branch, not the Phase 7 branch or every historical blob. It is not a full secret scan and does not establish that the current branch history is clean.
- The GitHub integration rejected the Dependabot alerts endpoint and does not expose Secret Scanning alert APIs in this workflow. Dependabot/Secret Scanning status therefore remains unverified; no clean-alert claim is made.
- The repository metadata confirms the repository is private and `main` is the default branch. Branch protection and ruleset enforcement remain unverified because the required settings endpoint was not available to this connection.

## Updated decision

No further automated dependency upgrades, lockfile, CI workflow, branch rule, or security alert setting was added. These require the real Flutter toolchain, owner review, and/or repository settings access. The next verification checkpoint should use a local clone to scan the full reachable Git history with an approved secret scanner, resolve dependencies and generate a genuine lockfile, and review package advisories against the resolved graph. If any real credential is found, revoke it before attempting history cleanup.
