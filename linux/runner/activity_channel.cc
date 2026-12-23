#include "activity_channel.h"

namespace {

FlValue* ListOf(const activity::Spans& spans) {
  FlValue* list = fl_value_new_list();
  for (const activity::Span& span : spans) {
    FlValue* gaps = fl_value_new_list();
    for (const activity::Gap& gap : span.gaps) {
      FlValue* item = fl_value_new_map();
      fl_value_set_string_take(item, "s", fl_value_new_int(gap.start));
      fl_value_set_string_take(item, "e", fl_value_new_int(gap.end));
      fl_value_set_string_take(item, "k",
                               fl_value_new_string(gap.away ? "away" : "idle"));
      fl_value_append_take(gaps, item);
    }
    FlValue* map = fl_value_new_map();
    fl_value_set_string_take(map, "appId",
                             fl_value_new_string(span.app_id.c_str()));
    fl_value_set_string_take(map, "appName",
                             fl_value_new_string(span.app_name.c_str()));
    fl_value_set_string_take(map, "start", fl_value_new_int(span.start));
    fl_value_set_string_take(map, "end", fl_value_new_int(span.end));
    fl_value_set_string_take(map, "gaps", gaps);
    if (!span.title.empty()) {
      fl_value_set_string_take(map, "title",
                               fl_value_new_string(span.title.c_str()));
    }
    fl_value_append_take(list, map);
  }
  return list;
}

// |key|'s value in |args| when it is a |type|, else null.
FlValue* Find(FlValue* args, const char* key, FlValueType type) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return nullptr;
  }
  FlValue* value = fl_value_lookup_string(args, key);
  return value != nullptr && fl_value_get_type(value) == type ? value : nullptr;
}

std::vector<std::string> TextsIn(FlValue* args, const char* key) {
  std::vector<std::string> out;
  FlValue* list = Find(args, key, FL_VALUE_TYPE_LIST);
  if (list == nullptr) return out;
  for (size_t i = 0; i < fl_value_get_length(list); ++i) {
    FlValue* item = fl_value_get_list_value(list, i);
    if (fl_value_get_type(item) == FL_VALUE_TYPE_STRING) {
      out.push_back(fl_value_get_string(item));
    }
  }
  return out;
}

}  // namespace

ActivityChannel::ActivityChannel(FlBinaryMessenger* messenger) {
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  channel_ = fl_method_channel_new(messenger, "invoice_ninja/activity",
                                   FL_METHOD_CODEC(codec));
  recorder_ = std::make_unique<ActivityRecorder>(
      [this](const activity::Spans& spans) {
        g_autoptr(FlValue) args = fl_value_new_map();
        fl_value_set_string_take(args, "spans", ListOf(spans));
        fl_value_set_string_take(
            args, "titles", fl_value_new_bool(recorder_->TitlesReadable()));
        fl_method_channel_invoke_method(channel_, "recorderSpans", args,
                                        nullptr, nullptr, nullptr);
      });
  fl_method_channel_set_method_call_handler(channel_, OnCall, this, nullptr);
}

ActivityChannel::~ActivityChannel() {
  recorder_->Stop();
  fl_method_channel_set_method_call_handler(channel_, nullptr, nullptr,
                                            nullptr);
  g_object_unref(channel_);
}

void ActivityChannel::OnCall(FlMethodChannel*, FlMethodCall* call,
                             gpointer data) {
  static_cast<ActivityChannel*>(data)->Answer(call);
  activity::ScrubStack();
}

void ActivityChannel::Answer(FlMethodCall* call) {
  const std::string method = fl_method_call_get_name(call);
  FlValue* args = fl_method_call_get_args(call);
  g_autoptr(FlMethodResponse) response = nullptr;
  if (method == "recorderStart") {
    ActivityRecorder::Settings settings;
    FlValue* titles = Find(args, "titles", FL_VALUE_TYPE_BOOL);
    settings.titles = titles != nullptr && fl_value_get_bool(titles);
    settings.excluded = TextsIn(args, "excluded");
    settings.browsers = TextsIn(args, "browsers");
    if (recorder_->Start(settings)) {
      // A quit keeps nothing here: Dart stops the recorder first.
      g_autoptr(FlValue) none = fl_value_new_list();
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(none));
    } else {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "recorder", "This desktop shows no windows to record", nullptr));
    }
  } else if (method == "recorderStop") {
    g_autoptr(FlValue) spans = ListOf(recorder_->Stop());
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(spans));
  } else if (method == "recorderDiscard") {
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  } else if (method == "recorderStatus") {
    g_autoptr(FlValue) status = fl_value_new_map();
    fl_value_set_string_take(status, "titles",
                             fl_value_new_bool(recorder_->TitlesReadable()));
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(status));
  } else if (method == "runningApps") {
    g_autoptr(FlValue) apps = fl_value_new_list();
    for (const auto& app : recorder_->RunningApps()) {
      FlValue* item = fl_value_new_map();
      fl_value_set_string_take(item, "id",
                               fl_value_new_string(app.first.c_str()));
      fl_value_set_string_take(item, "name",
                               fl_value_new_string(app.second.c_str()));
      fl_value_append_take(apps, item);
    }
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(apps));
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }
  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(call, response, &error)) {
    g_warning("Failed to respond to %s: %s", method.c_str(), error->message);
  }
}
