#include "desktop_channel.h"

#include <gio/gio.h>
#include <gtk/gtk.h>

namespace {

FlMethodChannel* channel = nullptr;
FlView* channel_view = nullptr;

// URIs of the files last put on the clipboard.
GPtrArray* clip_uris = nullptr;

enum ClipTarget { kGnomeCopied, kUriList, kText };

GPtrArray* string_list(FlValue* args, const char* key) {
  GPtrArray* out = g_ptr_array_new_with_free_func(g_free);
  FlValue* list = args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP
                      ? fl_value_lookup_string(args, key)
                      : nullptr;
  if (list == nullptr || fl_value_get_type(list) != FL_VALUE_TYPE_LIST) {
    return out;
  }
  for (size_t i = 0; i < fl_value_get_length(list); i++) {
    FlValue* v = fl_value_get_list_value(list, i);
    if (fl_value_get_type(v) == FL_VALUE_TYPE_STRING) {
      g_ptr_array_add(out, g_strdup(fl_value_get_string(v)));
    }
  }
  return out;
}

const gchar* string_arg(FlValue* args, const char* key) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* v = fl_value_lookup_string(args, key);
  return v != nullptr && fl_value_get_type(v) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(v)
             : nullptr;
}

void clip_get(GtkClipboard*, GtkSelectionData* data, guint info, gpointer) {
  if (clip_uris == nullptr) return;
  GString* s = g_string_new(info == kGnomeCopied ? "copy" : "");
  for (guint i = 0; i < clip_uris->len; i++) {
    const gchar* uri = static_cast<const gchar*>(clip_uris->pdata[i]);
    switch (info) {
      case kGnomeCopied:
        g_string_append_printf(s, "\n%s", uri);
        break;
      case kUriList:
        g_string_append_printf(s, "%s\r\n", uri);
        break;
      default: {
        g_autofree gchar* path = g_filename_from_uri(uri, nullptr, nullptr);
        g_string_append_printf(s, "%s%s", i == 0 ? "" : "\n",
                               path != nullptr ? path : uri);
      }
    }
  }
  if (info == kText) {
    gtk_selection_data_set_text(data, s->str, s->len);
  } else {
    gtk_selection_data_set(data, gtk_selection_data_get_target(data), 8,
                           reinterpret_cast<const guchar*>(s->str), s->len);
  }
  g_string_free(s, TRUE);
}

void clip_clear(GtkClipboard*, gpointer) {}

FlValue* copy_files(FlValue* args) {
  g_autoptr(GPtrArray) paths = string_list(args, "paths");
  if (clip_uris != nullptr) g_ptr_array_unref(clip_uris);
  clip_uris = g_ptr_array_new_with_free_func(g_free);
  for (guint i = 0; i < paths->len; i++) {
    gchar* uri = g_filename_to_uri(static_cast<gchar*>(paths->pdata[i]),
                                   nullptr, nullptr);
    if (uri != nullptr) g_ptr_array_add(clip_uris, uri);
  }
  static const GtkTargetEntry targets[] = {
      {const_cast<gchar*>("x-special/gnome-copied-files"), 0, kGnomeCopied},
      {const_cast<gchar*>("text/uri-list"), 0, kUriList},
      {const_cast<gchar*>("UTF8_STRING"), 0, kText},
      {const_cast<gchar*>("text/plain;charset=utf-8"), 0, kText},
      {const_cast<gchar*>("text/plain"), 0, kText},
  };
  GtkClipboard* cb = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  gboolean ok = gtk_clipboard_set_with_data(cb, targets, G_N_ELEMENTS(targets),
                                            clip_get, clip_clear, nullptr);
  // Lets a clipboard manager keep the files after Gallery quits.
  gtk_clipboard_set_can_store(cb, nullptr, 0);
  return fl_value_new_bool(ok);
}

FlValue* show_in_file_manager(FlValue* args) {
  const gchar* path = string_arg(args, "path");
  if (path == nullptr) return fl_value_new_bool(FALSE);
  g_autofree gchar* uri = g_filename_to_uri(path, nullptr, nullptr);
  if (uri == nullptr) return fl_value_new_bool(FALSE);

  g_autoptr(GError) error = nullptr;
  g_autoptr(GDBusConnection) bus =
      g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (bus != nullptr) {
    GVariantBuilder uris;
    g_variant_builder_init(&uris, G_VARIANT_TYPE("as"));
    g_variant_builder_add(&uris, "s", uri);
    g_autoptr(GVariant) reply = g_dbus_connection_call_sync(
        bus, "org.freedesktop.FileManager1", "/org/freedesktop/FileManager1",
        "org.freedesktop.FileManager1", "ShowItems",
        g_variant_new("(ass)", &uris, ""), nullptr, G_DBUS_CALL_FLAGS_NONE,
        5000, nullptr, &error);
    if (reply != nullptr) return fl_value_new_bool(TRUE);
  }

  // No file manager service: open the folder without selecting the file.
  g_autofree gchar* dir = g_path_get_dirname(path);
  g_autofree gchar* dir_uri = g_filename_to_uri(dir, nullptr, nullptr);
  return fl_value_new_bool(
      dir_uri != nullptr &&
      g_app_info_launch_default_for_uri(dir_uri, nullptr, nullptr));
}

FlValue* trash_files(FlValue* args) {
  g_autoptr(GPtrArray) paths = string_list(args, "paths");
  FlValue* failed = fl_value_new_list();
  for (guint i = 0; i < paths->len; i++) {
    const gchar* path = static_cast<gchar*>(paths->pdata[i]);
    g_autoptr(GFile) file = g_file_new_for_path(path);
    if (!g_file_trash(file, nullptr, nullptr)) {
      fl_value_append_take(failed, fl_value_new_string(path));
    }
  }
  return failed;
}

FlValue* pick_folder(FlValue* args) {
  GtkWindow* window =
      GTK_WINDOW(gtk_widget_get_toplevel(GTK_WIDGET(channel_view)));
  const gchar* title = string_arg(args, "title");
  const gchar* accept = string_arg(args, "accept");
  GtkFileChooserNative* dialog = gtk_file_chooser_native_new(
      title != nullptr ? title : "Choose a folder", window,
      GTK_FILE_CHOOSER_ACTION_SELECT_FOLDER,
      accept != nullptr ? accept : "_Select", "_Cancel");
  const gchar* start = string_arg(args, "start");
  if (start != nullptr) {
    gtk_file_chooser_set_current_folder(GTK_FILE_CHOOSER(dialog), start);
  }
  FlValue* result = fl_value_new_null();
  if (gtk_native_dialog_run(GTK_NATIVE_DIALOG(dialog)) ==
      GTK_RESPONSE_ACCEPT) {
    g_autofree gchar* folder =
        gtk_file_chooser_get_filename(GTK_FILE_CHOOSER(dialog));
    if (folder != nullptr) {
      fl_value_unref(result);
      result = fl_value_new_string(folder);
    }
  }
  g_object_unref(dialog);
  return result;
}

void method_call_cb(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const gchar* name = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  g_autoptr(FlValue) result = nullptr;
  if (g_strcmp0(name, "copyFiles") == 0) {
    result = copy_files(args);
  } else if (g_strcmp0(name, "showInFileManager") == 0) {
    result = show_in_file_manager(args);
  } else if (g_strcmp0(name, "trash") == 0) {
    result = trash_files(args);
  } else if (g_strcmp0(name, "pickFolder") == 0) {
    result = pick_folder(args);
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, result, nullptr);
}

}  // namespace

void desktop_channel_register(FlView* view) {
  channel_view = view;
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(fl_view_get_engine(view)),
      "gallery/desktop", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(channel, method_call_cb, nullptr,
                                            nullptr);
}
