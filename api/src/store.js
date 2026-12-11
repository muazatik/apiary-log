import { CosmosClient } from '@azure/cosmos';
import { ManagedIdentityCredential, DefaultAzureCredential } from '@azure/identity';

/** Cosmos DB store. Authenticates with the container app's managed identity (no keys). */
export function cosmosStore({ endpoint, database = 'apiary', managedIdentityClientId }) {
  const credential = managedIdentityClientId
    ? new ManagedIdentityCredential({ clientId: managedIdentityClientId })
    : new DefaultAzureCredential();
  const db = new CosmosClient({ endpoint, aadCredentials: credential }).database(database);
  const hives = db.container('hives');
  const inspections = db.container('inspections');

  const query = async (container, owner, sql, params = []) => {
    const { resources } = await container.items
      .query({ query: sql, parameters: [{ name: '@o', value: owner }, ...params] }, { partitionKey: owner })
      .fetchAll();
    return resources;
  };
  const read = async (container, owner, id) => {
    const { resource } = await container.item(id, owner).read();
    return resource ?? null;
  };

  return {
    listHives: (o) => query(hives, o, 'SELECT * FROM c WHERE c.ownerId = @o ORDER BY c.createdAt DESC'),
    getHive: (o, id) => read(hives, o, id),
    putHive: async (hive) => (await hives.items.upsert(hive)).resource,
    async deleteHive(o, id) {
      const items = await query(inspections, o, 'SELECT c.id FROM c WHERE c.ownerId = @o AND c.hiveId = @h', [
        { name: '@h', value: id },
      ]);
      await Promise.all(items.map((i) => inspections.item(i.id, o).delete()));
      await hives.item(id, o).delete().catch((e) => {
        if (e.code !== 404) throw e;
      });
    },
    listInspections: (o, hiveId) =>
      query(inspections, o, 'SELECT * FROM c WHERE c.ownerId = @o AND c.hiveId = @h ORDER BY c.date DESC', [
        { name: '@h', value: hiveId },
      ]),
    getInspection: (o, id) => read(inspections, o, id),
    putInspection: async (i) => (await inspections.items.upsert(i)).resource,
  };
}

/** In-memory store used by the unit tests. */
export function memoryStore() {
  const hives = new Map();
  const inspections = new Map();
  const k = (o, id) => `${o}/${id}`;
  const clone = (v) => (v ? structuredClone(v) : null);
  return {
    listHives: async (o) => [...hives.values()].filter((h) => h.ownerId === o).map(clone),
    getHive: async (o, id) => clone(hives.get(k(o, id))),
    putHive: async (h) => {
      hives.set(k(h.ownerId, h.id), clone(h));
      return h;
    },
    async deleteHive(o, id) {
      hives.delete(k(o, id));
      for (const [key, i] of inspections) if (i.ownerId === o && i.hiveId === id) inspections.delete(key);
    },
    listInspections: async (o, hiveId) =>
      [...inspections.values()].filter((i) => i.ownerId === o && i.hiveId === hiveId).map(clone),
    getInspection: async (o, id) => clone(inspections.get(k(o, id))),
    putInspection: async (i) => {
      inspections.set(k(i.ownerId, i.id), clone(i));
      return i;
    },
  };
}
