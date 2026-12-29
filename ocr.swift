import Vision; import AppKit
let dir = CommandLine.arguments[1]
for n in try FileManager.default.contentsOfDirectory(atPath: dir).sorted() where n.hasSuffix(".png") {
  let r = VNRecognizeTextRequest(); r.recognitionLevel = .accurate; r.usesLanguageCorrection = false
  try VNImageRequestHandler(url: URL(fileURLWithPath: dir+"/"+n)).perform([r])
  print(n, (r.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:"|"))
}
