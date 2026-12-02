# AItronics IoT Cloud

An independent Next.js application. This is an initial foundation, **not a
production-ready IoT platform**. It currently provides password sign-in,
organization creation and switching, and an organization-scoped device
registry with device renaming, a basic audit trail, and preliminary EMQX and Mosquitto integrations. It does not provide
production-ready MQTT operations or the other
platform features described in the original specification.

Organization members can download a CSV of all accessible non-deleted devices,
including disabled and maintenance devices.
The export uses paginated reads, not a database snapshot, so concurrent changes
may affect its contents. A failed transfer must be retried. To reduce spreadsheet
formula injection, values that could be interpreted as formulas are prefixed
with an apostrophe; use care when opening CSV files in spreadsheet software.

## Architecture

- Next.js server rendering and actions use a public Supabase key and the
  signed-in user's session. MQTT callbacks use a separate restricted database
  login; Mosquitto provisioning uses a server-side Dynamic Security administrator.
  No Supabase service-role key is used by the app.
- Self-hosted Supabase provides Auth, PostgreSQL and the PostgREST API.
- PostgreSQL row-level security restricts organizations and devices to approved
  users with active organization membership. Admins and managers can register devices.
- Organization creation and its initial administrator membership happen in one
  database function and transaction.
- Database triggers record selected organization, membership, device and MQTT
  credential changes. Only organization admins can read their audit events;
  credential hashes and arbitrary device metadata are excluded.

The fixed roles in the initial migration are not the requested configurable
permission matrix. Account invitations, SSO, MFA and user administration are
not implemented. Provision users through the existing Supabase Auth setup and
explicitly approve each account as described below.

## Local setup

1. Use the existing self-hosted Supabase gateway at `https://gateway.thefina.com`.
   Secure it and configure Auth before use. Do not expose Supabase Studio or
   administrative credentials publicly. AItronics uses prefixed tables and
   functions in the existing `public` schema.
2. Back up the shared database, then run
   `supabase/migrations/20261207000000_consolidated.sql` using a privileged
   PostgreSQL migration connection. It requires PostgreSQL 15, Supabase Auth,
   and the `authenticated` and `anon` database roles. The transaction supports
   a clean install or the exact previously supplied initial, platform-admin,
   and organization-lifecycle schema states; running it again on a recognized
   completed schema preserves data. It refuses unrecognized schema or
   `PUBLIC`/`anon`/`authenticated` grant changes and rolls back rather than
   guessing. If it refuses your installation, do not bypass the check: compare
   the schema and permissions and plan a specific upgrade.

   The fingerprint is not a security audit: it does not check ownership,
   privileges of other roles, inherited privileges, or broker configuration.
   Review those independently. The SQL tests simulate Supabase roles and
   defaults; a real Supabase installation must still be validated.
3. Configure `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY` from `.env.example`.
   The URL must be reachable by the Next.js server. Use the public/anon key,
   never the service-role key. `.env.example` contains the gateway URL but no key.
4. An administrator must approve each existing Supabase Auth user using a
   privileged database connection, substituting the user's Auth UUID:

   ```sql
   insert into public.aitronics_org_approved_users (user_id)
   values ('USER_AUTH_UUID');
   ```

   Approval grants access to the application, not membership in other users'
   organizations. The account's existing Supabase sessions remain valid for
   other applications. Invitations are not implemented.
5. Install Node.js 22 or later. Then run `npm ci` and
   `npm run dev`. Sign in at http://localhost:3000.

## Coolify

Create a separate application resource with this repository and base directory
`/aitronics-iot-cloud`, using the included Dockerfile and port 3000. Configure
the runtime environment variables and `https://aitronics.org` as the domain.
Point the domain's DNS at the Coolify proxy and verify HTTPS before allowing
users to sign in. The existing Supabase gateway
must be reachable from the application. Manage
the existing storefront's deployment settings separately in Coolify.

Apply migrations before starting the application. This Dockerfile does not
deploy Supabase, EMQX or Redis, and does not run database migrations. Back up
the database and plan restores, upgrades, secrets, TLS and monitoring before
any production deployment.

Before deployment, test against an isolated Supabase environment: sign in,
create organizations and devices, and verify a second user cannot access the
first user's data. Configure Supabase Auth's site URL and redirect allowlist
for the intended domain and verify cookie/session refresh behind the proxy.
The application has not been validated against your actual Coolify and
Supabase configuration.

## EMQX integration (initial)

This integration is not yet validated against your EMQX installation. Configure
a dedicated PostgreSQL login with a strong password through your secret manager
and grant it only schema usage and execution of
`public.aitronics_org_mqtt_lookup(text, text)`. Do not grant table access or
membership in elevated roles. The database must be reachable privately from
the app; use authenticated, certificate-verified TLS where traffic crosses an
untrusted network. Set `MQTT_DATABASE_URL` and a long random
`EMQX_WEBHOOK_SECRET` as server-only runtime secrets, not in Git.

For example, a database administrator can create the role and grants below,
then configure its password or client-certificate authentication separately:

```sql
create role aitronics_org_mqtt_reader login noinherit;
grant usage on schema public to aitronics_org_mqtt_reader;
grant execute on function public.aitronics_org_mqtt_lookup(text, text)
  to aitronics_org_mqtt_reader;
```

In a shared database, verify the role's **effective** privileges, including
privileges granted to `PUBLIC` and role memberships, before connecting it.
This integration queries PostgreSQL for every authorization request and has
not been load-tested.

In EMQX 5.8+ or 6.x configure password authentication and authorization using
POST HTTP services. Use TLS and a private/restricted network for the callbacks;
add `Authorization: Bearer <EMQX_WEBHOOK_SECRET>` to both:

| Service | Path | JSON body fields |
| --- | --- | --- |
| Authentication | `/api/emqx/authenticate` | `username: ${username}`, `clientid: ${clientid}`, `password: ${password}` |
| Authorization | `/api/emqx/authorize` | `username: ${username}`, `clientid: ${clientid}`, `action: ${action}`, `topic: ${topic}` |

Set EMQX to deny anonymous connections and deny unmatched authentication and
authorization. Remove or disable other authenticators/authorizers that could
allow a denied or unavailable callback, and disable authorization caching.
Verify failure-closed behavior with your exact EMQX version before use.

Organization administrators select EMQX or Mosquitto for their organization.
New organizations default to EMQX. Both choices refer to centrally configured
brokers; per-organization broker URLs are not supported. An organization cannot
switch brokers while it has active credentials.

Admins and managers can issue one credential for a registered device. Its random
password is displayed once; only its SHA-256 hash is stored. The device must
connect with the displayed username, client ID and password. Its topic prefix
is `tenant/<organization-uuid>/device/<device-uuid>`; it may publish exactly
`/telemetry`, `/alarm` and `/event` and subscribe exactly to `/command` under
that prefix. Wildcards and shared subscriptions are denied.

Credential rotation, revocation UI and broker-side disconnection are not
implemented. Database revocation prevents future authentication and
publish/subscribe authorization, but does **not** disconnect an existing
session or remove an existing subscription; an operator must disconnect the
client in EMQX and clear its session. Do not rely on this as a complete
revocation system. Lost credentials require administrator intervention.

## Mosquitto integration (initial)

Mosquitto 2.x must run the Dynamic Security plugin, deny anonymous access and
use TLS. Configure the plugin's default `publishClientSend`,
`publishClientReceive` and `subscribe` access to deny. Remove other plugins,
authentication mechanisms, groups or default roles that could grant device
access beyond the assigned ACLs. Restrict changes to these defaults and test
them after every broker configuration change.

Set `MOSQUITTO_ADMIN_URL` to the broker's `mqtts://` endpoint and supply a
dedicated Dynamic Security administrator in `MOSQUITTO_ADMIN_USERNAME` and
`MOSQUITTO_ADMIN_PASSWORD`. Keep the credentials server-side, protect the
network path and use a certificate trusted by Node.js (or configure
`NODE_EXTRA_CA_CERTS`). This account can administer broker security and is
highly privileged; never expose it to browsers or organizations.

When an organization selects Mosquitto, issuing a device credential creates a
broker role and client with the same exact topic permissions described above.
The broker stores its own password verifier in addition to the database hash.
The application checks the deny defaults before provisioning, but cannot
prevent a broker administrator from weakening them later.

Provisioning spans PostgreSQL and Mosquitto and is not atomic. If provisioning
times out or fails after a credential is reserved, do not retry blindly or
switch brokers: a broker client or role may already exist. A platform
administrator must inspect and remove the corresponding Mosquitto client and
role, confirm the client is disconnected, and only then retire the database
credential. Mosquitto does not consult the database on each operation; changing
or revoking a database record alone does not revoke the broker client. There is
currently no automated reconciliation, rotation or revocation UI.

## Audit trail (initial)

Administrators can view the 25 most recent recorded changes in their
organization. Events record the Supabase user UUID where available, entity,
operation, timestamp and selected before/after fields. A credential event means
the database record was created or changed; it does not prove that broker
provisioning succeeded. Events created by privileged database operations may
have no user identity.

The trail is not comprehensive or tamper-proof: it does not currently record
login attempts, broker operations, IP addresses, user agents or failed actions,
and database administrators can alter it. Existing data is not backfilled.
Retention, external audit export and operational monitoring still need design.

## Platform administration

After running the consolidated installer, a database administrator
must bootstrap the first platform admin using an already approved Auth user UUID:

```sql
insert into public.aitronics_org_platform_admins (user_id)
values ('USER_AUTH_UUID');
```

The user can then sign in and open **Platform administration**. Platform admins
can approve or revoke access for existing Auth users, grant or remove platform
admin roles, and enable or disable EMQX and Mosquitto for new selections and
credential issuance. The organization directory shows limited organization
metadata and allows suspension or reactivation without exposing tenant devices.
Suspension blocks organization app access and new credential issuance, but
existing MQTT credentials and broker sessions continue working; separately
revoke credentials and disconnect devices on the broker if needed. An admin
cannot remove their own role, and an active admin
must have their role removed before their access can be revoked. Revoking
AItronics access does not revoke Supabase sessions or access to other apps.
Admin actions are recorded in a limited platform audit log; direct database
changes, including bootstrap, are not recorded.

Disabling a broker does not revoke existing credentials, disconnect devices, or
remove subscriptions. New organizations choose EMQX if enabled, otherwise
Mosquitto; if neither is enabled, organization creation fails. Broker
configuration and secrets remain in Coolify. Platform admins do not bypass
organization membership or gain access to tenant devices or audit logs merely
by holding the platform role. Protect administrator accounts; MFA is not yet
implemented in this application.

Platform admins can run connection checks without seeing or changing secrets.
The EMQX prerequisites check verifies the webhook secret is present and long
enough and that the configured restricted PostgreSQL login can execute the
lookup; it does not connect to EMQX or verify its callback configuration. The
Mosquitto check connects using the configured Dynamic Security administrator,
verifies TLS and the required deny defaults, but does not check other plugins,
roles or ACLs. Neither check proves the full integration is secure or working.

## Remaining work

The requested full MQTT management and ACL editor, telemetry pipeline, dashboards,
alerts, billing, configurable RBAC, full audit logging, developer API, complete platform admin,
invitations, OAuth/SSO, MFA, Kubernetes and CI/CD are not implemented. Further
security review, tenant-isolation integration tests, operational hardening and
representative load tests are essential before production or scale claims.
The SQL tests in `tests/` simulate the Auth roles and identity function on an
isolated PostgreSQL instance; they are not a substitute for end-to-end testing
against a real Supabase installation.
`tests/consolidated-install.sql` runs the installer twice and must only be run
on an isolated database bootstrapped with `tests/database-bootstrap.sql`.
