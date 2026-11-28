# synobck

Encrypted off-site backups of a Synology NAS using [rclone](https://rclone.org).

A small set of bash scripts, run from the DSM Task Scheduler, that:

- **back up**: `rclone sync` selected shared folders to an rclone
  [crypt](https://rclone.org/crypt/) remote, so file contents *and* names are
  encrypted before they leave the NAS
- **verify**: `rclone cryptcheck` the remote against the local files
- **export the DSM config**: save the system configuration (`.dss`), plus an
  optional tarball, into a folder that the next sync ships off-site
- **report**: send each result to [ntfy](https://ntfy.sh) and/or a Prometheus
  Pushgateway (both optional)

It was written for a [Hetzner Storage Box](https://www.hetzner.com/storage/storage-box)
over SFTP, but any [rclone backend](https://rclone.org/overview/) works.

## Layout

```
bin/rclone-backup.sh   rclone sync BACKUP_SRC -> BACKUP_DST
bin/rclone-check.sh    rclone cryptcheck BACKUP_SRC BACKUP_DST
bin/dsm-backup.sh      DSM config export (+ optional tarball)
lib/common.sh          shared code: config loading, logging, notifications
config/*.example       example configuration, copy and drop .example
```

All three scripts read `config/synobck.env`. Any `RCLONE_*` variable in there
is used by rclone the same way as the matching command line flag, so
`RCLONE_TRANSFERS=3` is `--transfers 3`. Each run writes its own log file to
`LOGDIR`.

## Requirements

- Synology DSM 7 (the rclone scripts run on any Linux box; only
  `dsm-backup.sh` needs DSM)
- [rclone](https://rclone.org/downloads/), see [Installing rclone](#installing-rclone)
- `curl` for notifications and metrics (part of DSM)

## Setup

1. **Get the code onto the NAS**, e.g. into the admin home. DSM has neither
   `git` nor `unzip`, but it has `curl` and `tar`:

   ```sh
   mkdir -p /volume1/homes/admin/synobck
   cd /volume1/homes/admin/synobck
   curl -fsSL https://github.com/pypb/synobck/archive/refs/heads/main.tar.gz \
     | tar xzf - --strip-components=1
   ```

   To update later, run the same `curl | tar` command again. It only
   overwrites the files from the repo; your files in `config/` and `log/`
   stay as they are.

2. **Create the config files** from the examples:

   ```sh
   for f in config/*.example; do cp "$f" "${f%.example}"; done
   chmod 600 config/rclone.conf config/synobck.env
   ```

3. **Set up the storage remote.** For a Hetzner Storage Box, create an SSH key
   and install it on the box (enable SSH support for the box in the Hetzner
   console first):

   ```sh
   ssh-keygen -t ed25519 -N '' -f config/id_ed25519
   cat config/id_ed25519.pub | ssh -p 23 uXXXXXX@uXXXXXX.your-storagebox.de install-ssh-key
   ```

   Then fill in host, user and `key_file` in `config/rclone.conf`.

4. **Set up encryption.** Make two strong passwords, put the output of
   `rclone obscure <password>` into `password` and `password2` in
   `config/rclone.conf`, or run
   `rclone config --config config/rclone.conf` to do it interactively.

   > **Store the passwords (or a copy of `rclone.conf`) somewhere other than
   > the NAS**, e.g. a password manager. If the NAS dies, they are the only
   > way to decrypt the backup.

5. **Choose what to back up** in `config/filter` (paths are relative to
   `BACKUP_SRC`, first match wins, see [rclone filtering](https://rclone.org/filtering/)),
   and adjust paths and settings in `config/synobck.env`.

6. **Test it**, as root:

   ```sh
   sudo -i
   /volume1/homes/admin/synobck/bin/rclone-backup.sh --dry-run
   ```

   Extra arguments go straight to rclone. Check the log in `LOGDIR`, then run
   it for real. The first sync can take days for a large NAS; `RCLONE_MAX_DURATION`
   stops each run after a while and the next one picks up where it left off.

## Installing rclone

rclone is a single static binary. Its downloads are zip files, and DSM has
no `unzip`, so use the Python that comes with DSM 7 to extract it. Pick
`linux-amd64` for Intel/AMD models or `linux-arm64` for ARM ones (check with
`uname -m`: `x86_64` is amd64, `aarch64` is arm64):

```sh
cd /tmp
curl -fsSLO https://downloads.rclone.org/rclone-current-linux-amd64.zip
python3 -m zipfile -e rclone-current-linux-amd64.zip .
mkdir -p /volume1/homes/admin/.local/bin
cp rclone-*-linux-amd64/rclone /volume1/homes/admin/.local/bin/
chmod 755 /volume1/homes/admin/.local/bin/rclone
rm -rf rclone-*-linux-amd64*
/volume1/homes/admin/.local/bin/rclone version
```

If `python3` isn't there, unzip the download on another computer and upload
the `rclone` binary with File Station instead.

Then point `RCLONE_BIN_DIR` in `config/synobck.env` at that directory. To
update rclone later, run `sudo /volume1/homes/admin/.local/bin/rclone selfupdate`.

## Scheduling

Run the scripts as **root** from DSM's Task Scheduler. A suggested schedule:

| Task          | Script                 | Schedule              |
| ------------- | ---------------------- | --------------------- |
| DSM config    | `bin/dsm-backup.sh`    | daily 01:00           |
| Backup        | `bin/rclone-backup.sh` | daily 02:00           |
| Verify        | `bin/rclone-check.sh`  | weekly, Sunday 08:00  |

Run the DSM export before the backup so it is included in the same night's
sync. `cryptcheck` reads every file on both sides, so it is slow and heavy on
the disks; weekly or monthly is plenty. Keep the check from overlapping a
long-running first sync.

### In the DSM web UI

1. Open **Control Panel → Task Scheduler**.
2. Click **Create → Scheduled Task → User-defined script**.
3. On the **General** tab, enter a task name (e.g. `synobck backup`), set
   **User** to `root` and tick **Enabled**.
4. On the **Schedule** tab, choose **Run on the following days** (daily, or
   pick weekdays) and set the **First run time**. Leave **Frequency** at
   once a day.
5. On the **Task Settings** tab, under **Run command → User-defined script**,
   enter the full path of the script:

   ```sh
   /volume1/homes/admin/synobck/bin/rclone-backup.sh
   ```

   Optionally tick **Send run details by email** and **Send run details only
   when the script terminates abnormally**. The scripts exit non-zero on
   failure, so this works as a fallback if notifications are not set up.
   (Email needs **Control Panel → Notification → Email** to be configured.)
6. Click **OK** and confirm with your password.

Repeat for the other scripts. To test a task right away, select it and click
**Run**. **Action → View result** shows the exit status and output of the
last runs.

### From the command line

DSM has no supported command for *creating* Task Scheduler tasks, so create
them in the UI. Once they exist, `synoschedtask` (as root) can list and run
them, which is handy for testing over SSH:

```sh
sudo synoschedtask --get                # list tasks and their ids
sudo synoschedtask --run id=<task id>   # run a task now
```

Editing `/etc/crontab` directly also works, but DSM may rewrite that file
when tasks change in the UI or on updates, and the tasks won't show up in
Task Scheduler. If you run the scripts somewhere other than DSM, a plain
cron entry works:

```cron
0 2 * * *  root  /opt/synobck/bin/rclone-backup.sh
0 8 * * 0  root  /opt/synobck/bin/rclone-check.sh
```

## Notifications and metrics

Set `NTFY_URL_INFO` (and optionally `NTFY_URL_ALERTS` and `NTFY_TOKEN`) to get
an ntfy message after every run. Successes go to the info topic at low
priority, failures to the alerts topic at high priority. The message is the
last line of the rclone log, normally the transfer summary.

Set `PUSHGW_URL` to push these gauges to a Prometheus Pushgateway, under
`job="synobck", instance="<HOST_TAG>", task="backup|check|dsm"`:

- `synobck_exit_code`
- `synobck_last_run_timestamp_seconds`
- `synobck_duration_seconds`

Something like `time() - synobck_last_run_timestamp_seconds{task="backup"} > 2 * 86400`
catches backups that silently stopped running.

## Restoring

Restore runs with the same config from any machine that has rclone and a copy
of `rclone.conf`:

```sh
export RCLONE_CONFIG=/path/to/rclone.conf
rclone lsd backup:volume1                          # list backed up folders
rclone copy backup:volume1/homes/alice ./restore   # restore a folder
rclone mount backup:volume1 /mnt/backup --read-only  # or browse it
```

Restore the DSM configuration through **Control Panel → Update & Restore →
Configuration Backup → Restore** with the `.dss` file.

## Things to know

- This is a mirror, not a versioned backup. Deleted or ransomware-encrypted
  files are deleted or overwritten on the remote at the next sync. Use
  snapshots on the remote side (Hetzner Storage Boxes have automatic
  snapshots) and/or set `RCLONE_BACKUP_DIR` to keep replaced files.
- With `RCLONE_DELETE_EXCLUDED=true` (the example default), anything you add
  to the excludes in `filter` is deleted from the remote on the next run.
- Don't change the crypt settings in `rclone.conf` after the first backup, or
  rclone can no longer read what's already there.
- `cryptcheck` needs a backend that supports MD5 or SHA1. For Storage Boxes
  that's what `md5sum_command`/`sha1sum_command` in the example are for.

## License

[Apache License 2.0](LICENSE)
