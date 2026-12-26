// REVIEW IN STAGING FIRST. PocketBase >=0.23 JS migration API.
// Additive only: one optional field on tasks and one new collection.
// Existing task records and the existing tasks access rules are not changed.
// Safe to run more than once. Deliberately no down migration, which would delete uploads.
migrate((app) => {
  const tasks = app.findCollectionByNameOrId('tasks');
  const users = app.findCollectionByNameOrId('users');
  const owner = tasks.fields.getByName('user');
  if (!owner || owner.type() !== 'relation' || owner.collectionId !== users.id) {
    throw new Error('Expected tasks.user to be a relation to users.');
  }

  const remindAt = tasks.fields.getByName('remind_at');
  if (!remindAt) {
    tasks.fields.add(new DateField({ name: 'remind_at' }));
    app.save(tasks);
  } else if (remindAt.type() !== 'date') {
    throw new Error('Conflicting existing field: remind_at');
  }

  let exists = true;
  try {
    app.findCollectionByNameOrId('task_files');
  } catch (_) {
    exists = false;
  }
  if (exists) return;

  const mine = '@request.auth.id != "" && user = @request.auth.id';
  app.save(new Collection({
    name: 'task_files',
    type: 'base',
    listRule: mine,
    viewRule: mine,
    // Both the file and the task it is attached to must belong to the caller.
    createRule: '@request.auth.id != "" && user = @request.auth.id && task.user = @request.auth.id',
    updateRule: null,
    deleteRule: mine,
    fields: [
      { name: 'task', type: 'relation', collectionId: tasks.id, maxSelect: 1, required: true, cascadeDelete: true },
      { name: 'user', type: 'relation', collectionId: users.id, maxSelect: 1, required: true, cascadeDelete: true },
      { name: 'name', type: 'text', required: true, max: 200 },
      // Protected: downloads need a short-lived token from the signed-in owner.
      { name: 'file', type: 'file', maxSelect: 1, maxSize: 10485760, required: true, protected: true, thumbs: ['160x160'] },
      { name: 'created', type: 'autodate', onCreate: true },
    ],
    indexes: ['CREATE INDEX idx_task_files_task ON task_files (task)'],
  }));
});
