using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Dodo.Core;

namespace Dodo.Desktop;

internal sealed class TranslationSettingsWindow : Window
{
    private readonly ITranslationSettings settings;
    private readonly ComboBox provider = new() { ItemsSource = new[] { "OpenAI", "DeepSeek" } };
    private readonly TextBox model = new();
    private readonly TextBox target = new();
    private readonly PasswordBox apiKey = new();
    private readonly TextBlock keyHint = DesktopStyle.Label(string.Empty, 12, DesktopStyle.Muted);
    private readonly TextBlock status = DesktopStyle.Label(string.Empty, 13, DesktopStyle.Ink);
    private readonly Dictionary<string, string> models = new()
    {
        ["OpenAI"] = "gpt-4o-mini",
        ["DeepSeek"] = "deepseek-flash"
    };
    private string? currentProvider;

    internal TranslationSettingsWindow(ITranslationSettings settings)
    {
        this.settings = settings;
        Title = "翻译设置";
        FontFamily = DesktopStyle.Font;
        Background = DesktopStyle.Background;
        var workArea = SystemParameters.WorkArea;
        Width = Math.Min(430, workArea.Width);
        MaxHeight = Math.Max(240, workArea.Height - 36);
        SizeToContent = SizeToContent.Height;
        WindowStartupLocation = WindowStartupLocation.CenterOwner;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        Topmost = true;
        UseLayoutRounding = true;
        AutomationProperties.SetAutomationId(this, "TranslationSettingsWindow");

        var form = new StackPanel();
        var description = DesktopStyle.Label("在线翻译仅向所选服务发送原文文本。", 13, DesktopStyle.Muted);
        description.Margin = new Thickness(0, 0, 0, 4);
        form.Children.Add(description);
        AddField(form, "服务", "TranslationProviderInput", provider);
        AddField(form, "模型", "TranslationModelInput", model);
        AddField(form, "目标语言", "TranslationTargetLanguageInput", target);
        AddField(form, "API 密钥", "TranslationApiKeyInput", apiKey);
        keyHint.Margin = new Thickness(0, 5, 0, 0);
        form.Children.Add(keyHint);
        AutomationProperties.SetAutomationId(status, "TranslationSettingsStatus");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        status.Margin = new Thickness(0, 6, 0, 0);
        form.Children.Add(status);

        var save = DesktopStyle.Action("保存", "SaveTranslationSettingsButton", primary: true);
        save.IsDefault = true;
        save.Click += (_, _) => Save();
        var cancel = DesktopStyle.Action("取消", "CancelTranslationSettingsButton");
        cancel.IsCancel = true;
        cancel.Margin = new Thickness(8, 0, 0, 0);
        var commands = new StackPanel
        {
            Orientation = Orientation.Horizontal,
            HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 12, 0, 0)
        };
        commands.Children.Add(save);
        commands.Children.Add(cancel);
        DockPanel.SetDock(commands, Dock.Bottom);

        var panel = new DockPanel();
        panel.Children.Add(commands);
        panel.Children.Add(new ScrollViewer { Content = form, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        var card = DesktopStyle.Card(panel);
        card.Margin = new Thickness(14);
        Content = card;

        provider.SelectionChanged += (_, _) => ChangeProvider();
        Load();
    }

    protected override void OnClosed(EventArgs e)
    {
        apiKey.Clear();
        base.OnClosed(e);
    }

    private static void AddField(Panel form, string title, string id, Control control)
    {
        var label = DesktopStyle.Label(title, 13, DesktopStyle.Ink, emphasized: true);
        label.Margin = new Thickness(0, 10, 0, 4);
        form.Children.Add(label);
        control.MinHeight = 30;
        control.Padding = new Thickness(7, 3, 7, 3);
        control.VerticalContentAlignment = VerticalAlignment.Center;
        AutomationProperties.SetAutomationId(control, id);
        AutomationProperties.SetName(control, title);
        form.Children.Add(control);
    }

    private void Load()
    {
        try
        {
            var profile = settings.Load();
            if (models.ContainsKey(profile.Provider))
            {
                models[profile.Provider] = profile.Model;
                provider.SelectedItem = profile.Provider;
            }
            target.Text = profile.TargetLanguage;
        }
        catch (Exception)
        {
            status.Text = "无法读取翻译设置，请检查后重试。";
        }

        if (provider.SelectedItem is null)
        {
            provider.SelectedIndex = 0;
        }
        if (string.IsNullOrWhiteSpace(target.Text))
        {
            target.Text = "简体中文";
        }
    }

    private void ChangeProvider()
    {
        if (provider.SelectedItem is not string selected)
        {
            return;
        }

        if (currentProvider is not null)
        {
            models[currentProvider] = model.Text;
        }
        currentProvider = selected;
        model.Text = models[selected];
        apiKey.Clear();

        try
        {
            keyHint.Text = settings.HasKey(selected)
                ? $"已保存 {selected} 的密钥，留空可保留。"
                : $"{selected} 尚未保存密钥。";
        }
        catch (Exception)
        {
            keyHint.Text = "无法读取密钥状态。";
        }
    }

    private void Save()
    {
        var modelName = model.Text.Trim();
        var language = target.Text.Trim();
        if (currentProvider is null || modelName.Length == 0 || language.Length == 0)
        {
            status.Text = "请选择服务并填写模型和目标语言。";
            return;
        }

        try
        {
            var password = apiKey.Password;
            settings.Save(new TranslationProfile(currentProvider, modelName, language),
                string.IsNullOrWhiteSpace(password) ? string.Empty : password);
        }
        catch (Exception)
        {
            status.Text = "无法保存翻译设置，请重试。";
            return;
        }

        apiKey.Clear();
        DialogResult = true;
    }
}
