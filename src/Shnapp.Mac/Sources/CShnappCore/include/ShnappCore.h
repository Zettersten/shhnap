#ifndef SHNAPP_CORE_BRIDGE_H
#define SHNAPP_CORE_BRIDGE_H

/* Each function returns a UTF-8 JSON envelope:
 *   {"ok":true,"value":...}  or  {"ok":false,"error":"..."}
 * Release the returned pointer with shnapp_string_free. */

char *shnapp_list_summaries(const char *root_path);
char *shnapp_open_document(const char *root_path, const char *document_id);
char *shnapp_save_document(const char *root_path, const char *document_json);
char *shnapp_delete_document(const char *root_path, const char *document_id);
char *shnapp_document_directory(const char *root_path, const char *document_id);
char *shnapp_load_settings(const char *root_path);
char *shnapp_save_settings(const char *root_path, const char *settings_json);
char *shnapp_list_video_projects(const char *root_path);
char *shnapp_open_video_project(const char *root_path, const char *project_id);
char *shnapp_save_video_project(const char *root_path, const char *project_json);
char *shnapp_create_video_project(const char *root_path, const char *request_json);
char *shnapp_prepare_video_project_directory(const char *root_path, const char *project_id);
char *shnapp_video_project_directory(const char *root_path, const char *project_id);
char *shnapp_import_video_asset(const char *root_path, const char *request_json);
char *shnapp_video_asset_path(const char *root_path, const char *request_json);
void shnapp_string_free(char *value);

#endif
