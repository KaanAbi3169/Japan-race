# Deployment

Everything here except the first start of Studio works in a browser on a phone or tablet. Nothing is published
automatically. State on 2026-12-24: workflow written and tested against simulated answers; **no real publish has happened**.

The repository, its logs and its artifacts are public. Never paste the key anywhere except in the GitHub secret field.

## 1. A place on Roblox (once for staging, later once for production)

The workflow updates an existing place, it cannot create one.

* **You already have a game** under https://create.roblox.com/dashboard/creations: use an unused one, for example the
  default place of a new account. Its content will be overwritten.
* **You have none:** on a Windows or Mac computer open Roblox Studio, choose Baseplate, then File, Publish. Roblox also documents a
  creation call (`POST /universes/v1/universes/create`, scope `universe:write`); the project has not tried it.

Keep the game private: Creator Dashboard, the game, Publish settings, Manage Audience.

Note both numbers from the browser address of the place page, `.../experiences/<universe id>/places/<place id>/configure`.

## 2. API key

The existing key was accepted by Roblox but has **no publish permission**.

1. Open https://create.roblox.com/dashboard/credentials?activeTab=ApiKeysTab with your user account. Group keys cannot publish.
2. Edit the key, or create one named `redline-staging`.
3. Access Permissions: add **universe**, select only the staging game, add the operation **publish** (`universe:publish`).
4. Leave IP restriction off, because GitHub runners have changing addresses. Set an expiry date and a calendar reminder.
5. Save. If a new key text is shown, copy it directly into GitHub (section 3).

A key that is not used for 60 days expires by itself.

## 3. GitHub settings

Repository, Settings, Environments:

1. Create `staging`. Add the secrets `ROBLOX_API_KEY`, `ROBLOX_PLACE_ID` and `ROBLOX_UNIVERSE_ID`. The two ids may also be
   variables, but variables are readable in public logs.
2. Create `production` with its own key and ids. Tick **Required reviewers** and enter yourself. Under deployment branches and tags allow
   only `main` and `v*`.
3. Afterwards delete the repository-wide `ROBLOX_API_KEY` under Settings, Secrets and variables, Actions, so that a workflow without an environment cannot
   read it. The key check workflow then needs an environment as well.

## 4. Protect main

Settings, Rules, Rulesets, New branch ruleset: target the default branch; require a pull request and the status check `check`; block force
pushes.

## 5. Publish

1. GitHub, Actions, **Publish to Roblox**, Run workflow. GitHub shows the button only after `deploy.yml` is on the default branch.
2. First run: `staging` and `dry-run`. It builds, runs all checks and validates the file and settings. Nothing is sent.
3. Second run: `staging` and `publish`. The log ends with `PUBLISHED revision <number>`.
4. Open the game in the Roblox app and play the checklist below.
5. Production: choose branch `main`, `production`, `publish`, type `PRODUCTION`, then approve the waiting run.

Players on running servers keep the old version. To move them: Creator Dashboard, the game, Restart Servers, **Restart only servers with
outdated versions**.

If the log says that the upload may have been accepted, look at the version history of the place before starting again.

## 6. Settings the upload does not change

* **Enable Mesh / Image APIs** (game, Configure, Settings). The hero car needs it while it is shown through `EditableMesh`.
* Audience, content questionnaire, devices, private servers, products and badges.
* Stored instances of type `EditableImage`, `EditableMesh`, `PartOperation`, `SurfaceAppearance` and `BaseWrap`: publish these from Studio.

Release needs an age check, an account in good standing that is at least 2 days old, and the content questionnaire. Reaching all ages has more conditions, among them
2-step verification and a subscription or a refundable fee. Costs and publication are decided by the owner only.

## 7. Checklist after a publish

1. The game loads; the developer console (`/console` in chat) shows no error.
2. The car drives, brakes and resets on the device used.
3. A second player joins and sees the car.
4. The revision and commit are added to `CHANGELOG.md`.

## 8. Rollback

* **From a tablet:** run the publish workflow again and choose the last good `v*` tag as source. The same checks apply. This
  needs a tag for every production release: GitHub, Releases, Draft a new release.
* **From a computer:** restore the older version in the place's version history, then publish it.
* Then restart outdated servers. Player data is not rolled back; schema changes therefore have to be readable by the previous build.

## 9. Local use

    tools/setup.sh && tools/check.sh
    python3 tools/studio/publish_place.py build/redline.rbxl     # dry run

Source: https://create.roblox.com/docs/cloud/guides/usage-place-publishing.md
