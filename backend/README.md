# BAKE TAXI API — development scaffold

This is an initial API implementation for local development and integration
testing. It is **not ready for public deployment**.

## Run locally

```bash
cd backend
python -m venv .venv
# Windows: .venv\\Scripts\\activate
# macOS/Linux: source .venv/bin/activate
pip install -r requirements.txt
uvicorn app.main:app --reload
```

Health check: `GET http://127.0.0.1:8000/health`  
Interactive API docs: `http://127.0.0.1:8000/docs`

For this prototype, requests use the temporary `X-Dev-User-Id` header.
This header is **not authentication**. Before internet deployment it must be
replaced with verified JWT/OIDC tokens, role checks and driver verification.
Also required before production: PostgreSQL, migrations, rate limits, audit
logs, secrets management, HTTPS, privacy/retention policy and monitoring.

The SQLite database is created automatically at `backend/jibek.sqlite3`;
override with `BAKE_TAXI_DB_PATH` (legacy `JIBEK_DB_PATH` is still accepted).

## Current endpoints

- `POST /v1/orders` — passenger creates an order.
- `PUT /v1/driver/presence` — driver publishes online/offline status and selected services.
- `GET /v1/driver/orders/available?services=cityTaxi&services=parcel` — driver searches compatible open orders.
- `POST /v1/orders/{id}/accept` — atomic accept; only one driver can win.
- `PATCH /v1/orders/{id}/status` — role-aware status transition: passengers can cancel before the trip starts; assigned drivers advance trip statuses.
- `GET /v1/orders/{id}` — passenger or assigned driver reads the order.
- `GET /v1/driver/orders/active` — restore the driver's active order after reopening the app.

Driver online status and service preferences are persisted by the development API. This is not yet a full dispatch/heartbeat system; stale online sessions need expiry before production.

A driver cannot accept another order while an accepted, arriving or in-progress order is active.

The current `X-Dev-User-Id` identity is still a development shim; it does not establish passenger/driver roles or verify a driver's eligibility. Do not expose these endpoints to the public internet. No real
SMS login, payments, push notifications, live GPS or production dispatch exists.


## Intercity parcel dispatch (development)

- Passenger intercity screen offers two order types: a passenger trip or an intercity parcel.
- Intercity parcels use the separate `intercityParcel` service type, so local `parcel` deliveries remain unchanged.
- Drivers who select `intercity` receive `intercityParcel` orders in the same available-orders feed.
- The passenger sets the requested delivery price; the driver accepts the order through the existing atomic acceptance endpoint.
- `GET /v1/config/services` exposes the public parcel-service availability flag.
- `GET /v1/admin/parcels` lists intercity parcel orders.
- `PUT /v1/admin/services/parcel` enables or pauses new intercity parcel orders with JSON `{"enabled":true|false}`.
- Admin endpoints require the temporary `X-Dev-User-Id` to be included in the server environment variable `BAKE_TAXI_ADMIN_IDS` (comma-separated). This is a development-only allowlist, not production authentication.

Pausing the service blocks new `intercityParcel` orders and removes them from the intercity driver feed. Existing orders remain stored and visible in the admin history.
