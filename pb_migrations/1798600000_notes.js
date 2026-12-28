// REVIEW IN STAGING FIRST. PocketBase >=0.23 JS migration API.
// Additive only: one optional yes/no field on tasks. Safe to run more than once.
migrate((app) => {
  const tasks = app.findCollectionByNameOrId('tasks');
  const note = tasks.fields.getByName('is_note');
  if (!note) {
    tasks.fields.add(new BoolField({ name: 'is_note' }));
    app.save(tasks);
  } else if (note.type() !== 'bool') {
    throw new Error('Conflicting existing field: is_note');
  }
});
