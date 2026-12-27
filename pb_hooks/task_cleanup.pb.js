// Deletes tasks, with their attachments, one week after they are completed.
cronAdd("delete-old-completed-tasks", "*/5 * * * *", () => {
    const week = 7 * 24 * 60 * 60 * 1000;
    const cutoff = new Date(Date.now() - week).toISOString().replace("T", " ");
    const records = $app.findRecordsByFilter(
        "tasks",
        "is_completed = true && completed_at != '' && completed_at <= {:cutoff}",
        "",
        0,
        0,
        { cutoff },
    );
    for (const record of records) {
        console.log("Deleting task completed over a week ago:", record.id);
        $app.delete(record);
    }
});
