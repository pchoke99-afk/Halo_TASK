// Stops anyone who can reach the server from creating an account.
// Existing accounts are unchanged. Add new ones from the PocketBase dashboard.
migrate((app) => {
  const users = app.findCollectionByNameOrId('users');
  users.createRule = null;
  app.save(users);
}, (app) => {
  const users = app.findCollectionByNameOrId('users');
  users.createRule = '';
  app.save(users);
});
