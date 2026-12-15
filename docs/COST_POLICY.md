# Zero-Cost MVP Policy

The first release must be developed, tested, and prepared using tools and services that can be used without payment or payment-card entry.

- No paid subscriptions, paid APIs, paid hosting, or billing activation without explicit owner approval.
- Firebase must remain on the Spark plan for the MVP. Do not link a Cloud Billing account.
- Use Firebase Authentication email/password. Phone/SMS authentication is excluded because SMS may be billed per message.
- Cloud Firestore is permitted only within the Spark no-cost quota. The current documented Standard-edition no-cost allowance is 1 GiB stored data, 50,000 document reads/day, 20,000 writes/day, 20,000 deletes/day, and 10 GiB outbound transfer/month. There is one free Firestore database per project.
- If a Spark quota is exceeded, the affected service can be shut off for the remainder of the month; do not upgrade the project to restore it without owner approval.
- App Check is a no-cost Firebase product. Provider-specific limitations and registration requirements still apply.
- Cloud Functions, Cloud Storage, Firebase Hosting, paid APIs, and other services that require Blaze for the intended use are excluded.
- Local development and APK builds are preferred over paid cloud build services.
- Free-tier quotas and provider terms must be rechecked before release and periodically thereafter.
- If a feature cannot be delivered safely within the free-tier constraints, disclose the limitation and request approval before changing the architecture.
