// A two-page form. Values live in the app even while their page is absent.
import std.ui;

let app = new ui.App();
let access = ["Private", "Team", "Public"];

def edit() {
    ui.title("Workspace")
    ui.caption("Settings are kept while you preview the workspace.")
    ui.card(() => {
        ui.label("Name")
        let name = app.input("name", "Workspace name");
        ui.label("Visibility")
        app.select("Visibility", access)
        app.disclosure("notifications", "Notifications", () => {
            app.checkbox("weekly", "Email a weekly summary", true)
            app.toggle("alerts", "Notify me when a build fails")
        })
        ui.row(() => {
            if ui.button("Reset").ghost().clicked() { app.clear() }
            ui.spacer()
            if ui.button("Preview", icon: "arrow-right").primary().disabled(name.trim() == "").clicked() { app.navigate("preview") }
        })
    })
}

def preview() {
    if ui.breadcrumbs(["Workspace", "Preview"]) == 0 { app.back() }
    ui.title(app.value("name"))
    ui.card(() => {
        ui.label("Visibility")
        ui.text(access[app.get("Visibility")])
        ui.separator()
        ui.label("Notifications")
        ui.text(app.get("weekly", 1) == 1 ? "Weekly summary on" : "Weekly summary off")
        ui.text(app.get("alerts") == 1 ? "Build alerts on" : "Build alerts off")
    })
    if ui.button("Edit", icon: "arrow-left").clicked() || ui.key("escape") { app.back() }
}

ui.window("Workspace", 520, 540)
app.page("edit", edit)
app.page("preview", preview)
app.run()
