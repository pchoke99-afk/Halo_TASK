// REVIEW IN STAGING FIRST. PocketBase >=0.23 JS migration API.
// Additive only: one optional text field on tasks. Safe to run more than once.
migrate((app) => {
  const tasks = app.findCollectionByNameOrId('tasks');
  const repeat = tasks.fields.getByName('repeat');
  if (!repeat) {
    tasks.fields.add(new TextField({ name: 'repeat', max: 20 }));
    app.save(tasks);
  } else if (repeat.type() !== 'text') {
    throw new Error('Conflicting existing field: repeat');
  }
});
