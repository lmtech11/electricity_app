import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

Future<String?> extractMeterReading(String imagePath) async {
  final textRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
  final inputImage = InputImage.fromFilePath(imagePath);
  final recognizedText = await textRecognizer.processImage(inputImage);

  String allText = recognizedText.text;
  RegExp regExp = RegExp(r'\d{4,7}');
  Iterable<Match> matches = regExp.allMatches(allText);

  textRecognizer.close();

  if (matches.isNotEmpty) {
    String longestMatch = matches
      .map((m) => m.group(0)!)
      .reduce((a, b) => a.length >= b.length ? a : b);
    return longestMatch;
  }

  return null;
}
