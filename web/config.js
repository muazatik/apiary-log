// Local placeholder. The deploy workflow overwrites this file with values from `terraform output`.
// None of these values are secrets (client IDs and URLs are public by design).
window.APP_CONFIG = {
  tenantId: '00000000-0000-0000-0000-000000000000',
  clientId: '00000000-0000-0000-0000-000000000000',
  apiUrl: 'http://localhost:8080',
  gaMeasurementId: '', // e.g. G-XXXXXXXXXX
};
