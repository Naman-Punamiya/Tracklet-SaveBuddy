import 'package:expense_tracker/core/theme/app_colors.dart';
import 'package:expense_tracker/services/book_pdf_service.dart';
import 'package:flutter/material.dart';

/// A compact, theme-consistent button that generates and exports a PDF
/// expense report for a specific book.
class DownloadPdfButton extends StatefulWidget {
  final String bookId;
  final String bookName;
  final BookPdfService? pdfService;
  final bool compact;

  const DownloadPdfButton({
    super.key,
    required this.bookId,
    required this.bookName,
    this.pdfService,
    this.compact = false,
  });

  @override
  State<DownloadPdfButton> createState() => _DownloadPdfButtonState();
}

class _DownloadPdfButtonState extends State<DownloadPdfButton> {
  bool _isGenerating = false;

  Future<void> _handleDownloadPdf() async {
    if (_isGenerating) return;
    final messenger = ScaffoldMessenger.of(context);
    final service = widget.pdfService ?? BookPdfService();

    setState(() {
      _isGenerating = true;
    });

    try {
      final result = await service.exportBookPdf(
        bookId: widget.bookId,
        fallbackBookName: widget.bookName,
      );

      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            result.savedToDownloads
                ? 'PDF saved to Downloads (${result.fileName})'
                : 'PDF exported: ${result.fileName}',
          ),
          backgroundColor: AppColors.income,
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 4),
          action: result.savedToDownloads
              ? SnackBarAction(
                  label: 'Share',
                  textColor: Colors.white,
                  onPressed: () {
                    service.sharePdf(
                      bytes: result.bytes,
                      fileName: result.fileName,
                    );
                  },
                )
              : null,
        ),
      );
    } catch (e) {
      debugPrint('Book PDF export failed: $e');
      if (!mounted) return;
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Failed to generate PDF report. Please try again.'),
          backgroundColor: AppColors.expense,
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isGenerating = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accentColor = isDark ? AppColors.primaryAccent : AppColors.primary;
    final bgColor = isDark
        ? AppColors.primaryAccent.withValues(alpha: 0.14)
        : AppColors.primaryTint;
    final borderColor = isDark
        ? AppColors.primaryAccent.withValues(alpha: 0.35)
        : AppColors.primary.withValues(alpha: 0.22);

    return Tooltip(
      message: 'Download PDF',
      child: Material(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: _isGenerating ? null : _handleDownloadPdf,
          borderRadius: BorderRadius.circular(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40, minWidth: 44),
            child: Container(
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 12 : 14,
                vertical: 8,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: borderColor, width: 0.9),
              ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isGenerating)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(accentColor),
                    ),
                  )
                else
                  Icon(
                    Icons.download_rounded,
                    size: 16,
                    color: accentColor,
                  ),
                const SizedBox(width: 5),
                Text(
                  _isGenerating ? 'Generating...' : 'Download PDF',
                  style: TextStyle(
                    fontSize: widget.compact ? 12.5 : 13,
                    fontWeight: FontWeight.w600,
                    color: accentColor,
                  ),
                ),
              ],
            ),
            ),
          ),
        ),
      ),
    );
  }
}
