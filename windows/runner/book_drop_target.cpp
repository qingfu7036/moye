#include "book_drop_target.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <filesystem>
#include <string>
#include <utility>

#include "utils.h"

namespace {

flutter::MethodChannel<> BookChannel(flutter::BinaryMessenger* messenger) {
  return {messenger, "app.moye/book_drop",
          &flutter::StandardMethodCodec::GetInstance()};
}

FORMATETC FileFormat() {
  return {CF_HDROP, nullptr, DVASPECT_CONTENT, -1, TYMED_HGLOBAL};
}

flutter::EncodableList ReadPaths(IDataObject* data) {
  flutter::EncodableList paths;
  auto format = FileFormat();
  STGMEDIUM medium{};
  if (FAILED(data->GetData(&format, &medium))) {
    return paths;
  }
  // OLE owns the storage. ReleaseStgMedium also handles pUnkForRelease.
  std::unique_ptr<STGMEDIUM, decltype(&::ReleaseStgMedium)> release(
      &medium, &::ReleaseStgMedium);
  if (medium.tymed != TYMED_HGLOBAL || !medium.hGlobal) {
    return paths;
  }
  const auto files = reinterpret_cast<HDROP>(medium.hGlobal);
  const UINT count = ::DragQueryFileW(files, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    const UINT length = ::DragQueryFileW(files, i, nullptr, 0);
    if (!length || length > UNICODE_STRING_MAX_CHARS) {
      continue;
    }
    std::wstring filename(length + 1, L'\0');
    if (::DragQueryFileW(files, i, filename.data(), length + 1) != length) {
      continue;
    }
    filename.resize(length);
    if (!std::filesystem::path(filename).is_absolute()) {
      continue;
    }
    auto utf8 = Utf8FromUtf16(filename.c_str());
    if (!utf8.empty()) {
      paths.emplace_back(std::move(utf8));
    }
  }
  return paths;
}

}  // namespace

BookDropTarget::Registration BookDropTarget::Attach(
    HWND view, HWND frame, flutter::BinaryMessenger* messenger) {
  Registration target(new BookDropTarget(messenger));
  // The child fills the client area. Only register the parent as a fallback.
  if (view && SUCCEEDED(::RegisterDragDrop(view, target.get()))) {
    target->registered_window_ = view;
  } else if (frame && SUCCEEDED(::RegisterDragDrop(frame, target.get()))) {
    target->registered_window_ = frame;
  } else {
    ::OutputDebugStringW(L"MOYE: failed to register file drop target.\n");
    return nullptr;
  }
  return target;
}

void BookDropTarget::Unregister::operator()(BookDropTarget* target) const {
  target->messenger_ = nullptr;
  target->active_ = false;
  if (target->registered_window_) {
    ::RevokeDragDrop(target->registered_window_);
  }
  target->Release();
}

HRESULT BookDropTarget::QueryInterface(REFIID iid, void** out) {
  if (!out) {
    return E_POINTER;
  }
  *out = nullptr;
  if (iid != IID_IUnknown && iid != IID_IDropTarget) {
    return E_NOINTERFACE;
  }
  *out = static_cast<IDropTarget*>(this);
  AddRef();
  return S_OK;
}

ULONG BookDropTarget::AddRef() {
  return ++references_;
}

ULONG BookDropTarget::Release() {
  const ULONG remaining = --references_;
  if (!remaining) {
    delete this;
  }
  return remaining;
}

HRESULT BookDropTarget::DragEnter(IDataObject* data, DWORD, POINTL,
                                  DWORD* effect) {
  if (!effect) {
    return E_POINTER;
  }
  auto format = FileFormat();
  if (!data || !(*effect & DROPEFFECT_COPY) ||
      data->QueryGetData(&format) != S_OK || !messenger_) {
    *effect = DROPEFFECT_NONE;
    return DragLeave();
  }
  if (!active_) {
    active_ = true;
    BookChannel(messenger_).InvokeMethod("enter", nullptr);
  }
  *effect = DROPEFFECT_COPY;
  return S_OK;
}

HRESULT BookDropTarget::DragOver(DWORD, POINTL, DWORD* effect) {
  if (!effect) {
    return E_POINTER;
  }
  *effect = active_ ? (*effect & DROPEFFECT_COPY) : DROPEFFECT_NONE;
  return S_OK;
}

HRESULT BookDropTarget::DragLeave() {
  if (active_) {
    active_ = false;
    if (messenger_) {
      BookChannel(messenger_).InvokeMethod("leave", nullptr);
    }
  }
  return S_OK;
}

HRESULT BookDropTarget::Drop(IDataObject* data, DWORD, POINTL, DWORD* effect) {
  if (!effect) {
    return E_POINTER;
  }
  const bool can_copy = active_ && data && (*effect & DROPEFFECT_COPY);
  *effect = DROPEFFECT_NONE;
  if (!can_copy) {
    return DragLeave();
  }
  auto paths = ReadPaths(data);
  // GetData can pump messages, including a window close.
  if (!active_ || !messenger_ || paths.empty()) {
    return DragLeave();
  }
  active_ = false;
  BookChannel(messenger_).InvokeMethod(
      "drop", std::make_unique<flutter::EncodableValue>(std::move(paths)));
  *effect = DROPEFFECT_COPY;
  return S_OK;
}
