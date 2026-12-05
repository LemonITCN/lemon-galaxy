namespace LemonGalaxy;

/// <summary>
/// 后台任务小工具。Windows 被控端界面另有一份同名的（它还要编 .NET 4.0 版，见那边的 App/Net40.cs）；
/// 主控端链接的共用客户端（Shared/Ipc）用到它。
/// </summary>
internal static class Bg
{
    public static Task<T> Run<T>(Func<T> f) => Task.Run(f);

    public static Task Run(Action f) => Task.Run(f);

    public static Task<T> Done<T>(T value) => Task.FromResult(value);

    /// <summary>由后台线程完成的任务：等它的代码不在完成它的线程上接着跑</summary>
    public static TaskCompletionSource<T> Tcs<T>() => new(TaskCreationOptions.RunContinuationsAsynchronously);
}
