#ifndef RUNNER_BOOK_DROP_TARGET_H_
#define RUNNER_BOOK_DROP_TARGET_H_

#include <windows.h>
#include <ole2.h>

#include <flutter/binary_messenger.h>

#include <atomic>
#include <memory>

// The window and OLE each own a reference. Disconnect the engine before
// releasing either one, even if a drag is still in progress.
class BookDropTarget final : public IDropTarget {
 public:
  struct Unregister {
    void operator()(BookDropTarget* target) const;
  };
  using Registration = std::unique_ptr<BookDropTarget, Unregister>;
  static Registration Attach(HWND view, HWND frame,
                             flutter::BinaryMessenger* messenger);

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID iid, void** out) override;
  ULONG STDMETHODCALLTYPE AddRef() override;
  ULONG STDMETHODCALLTYPE Release() override;
  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD keys,
                                      POINTL point, DWORD* effect) override;
  HRESULT STDMETHODCALLTYPE DragOver(DWORD keys, POINTL point,
                                     DWORD* effect) override;
  HRESULT STDMETHODCALLTYPE DragLeave() override;
  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD keys, POINTL point,
                                 DWORD* effect) override;

 private:
  explicit BookDropTarget(flutter::BinaryMessenger* messenger)
      : messenger_(messenger) {}
  ~BookDropTarget() = default;

  std::atomic<ULONG> references_{1};
  flutter::BinaryMessenger* messenger_;
  HWND registered_window_ = nullptr;
  bool active_ = false;
};

#endif  // RUNNER_BOOK_DROP_TARGET_H_
