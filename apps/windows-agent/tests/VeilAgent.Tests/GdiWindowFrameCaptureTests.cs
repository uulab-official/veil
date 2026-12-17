using Veil.Agent;

namespace VeilAgent.Tests;

public class GdiWindowFrameCaptureTests
{
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void CancelledCaptureCannotReplaceTheActiveStreamsComparisonBuffer(bool hasReplacementFrame)
    {
        var capture = new GdiWindowFrameCapture();
        const string windowId = "hwnd:00000010";
        var currentPixels = new byte[16];
        var retiredPixels = Enumerable.Repeat((byte)255, 16).ToArray();
        capture.TakeChangedRegion(windowId, retiredPixels, 2, 2);
        capture.ForgetWindow(windowId);
        if (hasReplacementFrame) capture.TakeChangedRegion(windowId, currentPixels, 2, 2);
        using var retired = new CancellationTokenSource();
        retired.Cancel();

        Assert.ThrowsAny<OperationCanceledException>(() =>
            capture.TakeChangedRegion(windowId, retiredPixels, 2, 2, retired.Token));

        var nextRegion = capture.TakeChangedRegion(windowId, currentPixels, 2, 2);
        if (hasReplacementFrame)
        {
            Assert.Null(nextRegion);
        }
        else
        {
            Assert.NotNull(nextRegion);
            Assert.True(nextRegion!.Covers(2, 2));
        }
    }

    [Fact]
    public void AnUnchangedCaptureHandsItsBufferToTheNextOne()
    {
        var capture = new GdiWindowFrameCapture();
        const string windowId = "hwnd:00000020";
        var first = capture.RentPixels(windowId, 16);
        Assert.NotNull(capture.TakeChangedRegion(windowId, first, 2, 2));

        // Nothing changed: the second buffer is not needed for comparison, so the next capture gets it back
        // instead of allocating a window-sized array again.
        var second = capture.RentPixels(windowId, 16);
        Assert.NotSame(first, second);
        Assert.Null(capture.TakeChangedRegion(windowId, second, 2, 2));
        Assert.Same(second, capture.RentPixels(windowId, 16));
    }

    [Fact]
    public void AChangedCaptureRecyclesTheBufferItReplaced()
    {
        var capture = new GdiWindowFrameCapture();
        const string windowId = "hwnd:00000021";
        var first = capture.RentPixels(windowId, 16);
        capture.TakeChangedRegion(windowId, first, 2, 2);
        var second = capture.RentPixels(windowId, 16);
        second[0] = 9;

        Assert.NotNull(capture.TakeChangedRegion(windowId, second, 2, 2));

        // `second` is now what the next capture is compared with, so only `first` may be written again.
        var third = capture.RentPixels(windowId, 16);
        Assert.Same(first, third);
        third[0] = 9;
        Assert.Null(capture.TakeChangedRegion(windowId, third, 2, 2));
    }

    [Fact]
    public void TheBufferStillComparedAgainstIsNeverHandedOut()
    {
        var capture = new GdiWindowFrameCapture();
        const string windowId = "hwnd:00000022";
        var pixels = new byte[16];
        capture.TakeChangedRegion(windowId, pixels, 2, 2);

        // A caller that passes the retained buffer again, or returns it, must not get it back to write into:
        // a capture written over its own comparison buffer would never differ from it.
        Assert.Null(capture.TakeChangedRegion(windowId, pixels, 2, 2));
        capture.ReturnPixels(windowId, pixels);
        Assert.NotSame(pixels, capture.RentPixels(windowId, 16));
    }

    [Fact]
    public void ASpareOfAnotherSizeOrAForgottenWindowAllocatesAgain()
    {
        var capture = new GdiWindowFrameCapture();
        const string windowId = "hwnd:00000023";
        var spare = new byte[16];
        capture.ReturnPixels(windowId, spare);
        Assert.Equal(64, capture.RentPixels(windowId, 64).Length);

        capture.ReturnPixels(windowId, spare);
        capture.ReturnPixels("hwnd:00000024", new byte[16]);
        capture.ForgetWindow(windowId);
        Assert.NotSame(spare, capture.RentPixels(windowId, 16));
        // Another window's spare is its own.
        Assert.Equal(16, capture.RentPixels("hwnd:00000024", 16).Length);
    }

    [Fact]
    public void ReturnsOneOnNonWindowsPlatforms()
    {
        if (OperatingSystem.IsWindows())
        {
            return;
        }

        Assert.Equal(1.0, GdiWindowFrameCapture.GetWindowScale(0));
    }

    [Fact]
    public void ReturnsOneForAnInvalidWindowHandle()
    {
        if (!OperatingSystem.IsWindows())
        {
            return;
        }

        // GetDpiForWindow returns 0 for a handle that doesn't identify a real window --
        // GetWindowScale must fall back to 1.0 (unscaled) rather than propagating a bogus
        // division result like 0 or NaN.
        Assert.Equal(1.0, GdiWindowFrameCapture.GetWindowScale(0));
    }
}
