# Generate Valadoc documentation (single unified documentation)
# valadoc is required - meson will fail during configuration if it's not found
#
# IMPORTANT: When adding/removing/changing source files in any library directory,
# you MUST update the input files list below to match. This includes:
# - libocsqlite, libocfiles, libocbwrap, libocmcp, liboccoder, libollmchat,
#   libochf, liboctools, libocvector, ollmapp, etc.
# Check the corresponding meson.build file in each library directory for the
# current list of source files. Many meson.build files note this explicitly.
#
# Markup rules for docblocks: docs/code-documentation.md
#   - Use {{{ }}} for literals; NOT {@code …} (valadoc error)
#   - File order: types/interfaces before users (see ChatUserInterface before Window)
# Verify locally: ninja -C build docs/valadoc
#
valadoc = find_program('valadoc', required: true)
valadoc_runner = find_program(
  meson.current_source_dir() / 'run-valadoc.sh'
)

# Use fake version file for valadoc (internal constant, not documented)

# Combined documentation for both base and UI libraries
# Output to build directory instead of source directory to keep generated files out of repository
# Valadoc creates a subdirectory with the package name (ollmchat) inside the specified directory
# So we point it to build/valadoc and it creates build/valadoc/ollmchat/
# IMPORTANT: We build docs in a slightly odd location (build/valadoc instead of standard build location),
# so we need to manually clean the directory before building to avoid "file already exists" errors.
# This clean step should NOT be removed - meson's automatic cleaning doesn't handle this case.
valadoc_dir = meson.project_build_root() / 'valadoc'
valadoc_gi = '../libocrpc/Gi.vala'
valadoc_gimock = '../libocrpc/GiMock.vala'
gi_valadoc_args = [girepository_vapi]
if girepository_2.found()
  valadoc_gi = '../libocrpc/Gi2.vala'
  valadoc_gimock = '../libocrpc/GiMock2.vala'
  gi_valadoc_args += '--define=GIREPOSITORY_2'
endif
valadoc_clean = custom_target('valadoc-clean',
  output: 'valadoc-clean',
  command: [
    find_program('sh'),
    '-c',
    '''if [ -d "@0@" ]; then
      # Remove the directory completely (valadoc needs to recreate it)
      rm -rf "@0@"
    fi'''.format(valadoc_dir)
  ],
  build_by_default: false
)

# IMPORTANT: We list ALL source files explicitly instead of using --pkg for internal libraries.
# This is because valadoc processes source files directly, and using --pkg with VAPI files
# causes duplicate definition errors (the VAPI contains the same definitions as the source files).
# When adding new libraries or files, add their source files to this list rather than using --pkg.
# NOTE: File order matters! Files that define types must come before files that use those types.
# Dependencies should be listed first (e.g., libocsqlite before liboccoder).
valadoc_docs = custom_target('valadoc',
  input: files(
    # libocsqlite sources (must come before libocfiles and liboccoder which use it)
    '../libocsqlite/Database.vala',
    '../libocsqlite/Query.vala',
    '../libocsqlite/Schema.vala',
    # libocrpc sources (OLLMrpc.register — before libocfiles/SQT/VectorMetadata.vala)
    '../libocrpc/namespace.vala',
    '../libocrpc/Bin/namespace.vala',  # Bin namespace documentation
    '../libocrpc/Bin/Serializable.vala',
    '../libocrpc/Bin/TypeOverride.vala',
    '../libocrpc/Bin/Stream.vala',
    '../libocrpc/Bin/StreamValue.vala',
    '../libocrpc/Bin/Json.vala',
    valadoc_gi,
    valadoc_gimock,
    '../libocrpc/Ffi.vala',
    '../libocrpc/Daemon.vala',
    '../libocrpc/Error.vala',
    '../libocrpc/Live/namespace.vala',
    '../libocrpc/Live/Interface.vala',
    '../libocrpc/Live/Subscription.vala',
    '../libocrpc/Live/Buffer.vala',
    '../libocrpc/Live/BufferStream.vala',
    '../libocrpc/Notification.vala',
    '../libocrpc/Request.vala',
    '../libocrpc/Response.vala',
    '../libocrpc/RpcErrorCode.vala',
    '../libocrpc/MockDispatch.vala',
    '../libocrpc/Transport/namespace.vala',  # Transport namespace documentation
    '../libocrpc/Transport/Listen.vala',
    '../libocrpc/Transport/Session.vala',
    '../libocrpc/Transport/Connection.vala',
    '../libocrpc/Live/BufferListen.vala',
    '../libocrpc/Live/Remote.vala',
    '../libocrpc/Live/Subscribe.vala',
    '../libocrpc/Live/Callback.vala',
    '../libocrpc/Live/Hook.vala',
    '../libocrpc/Live/Invoke.vala',
    '../libocrpc/Transport/TcpListen.vala',
    '../libocrpc/Transport/HttpReply.vala',
    '../libocrpc/Transport/HttpServer.vala',
    '../libocrpc/Transport/HttpClient.vala',
    '../libocrpc/Transport/HttpStream.vala',
    '../libocrpc/Transport/ReplyInputStream.vala',
    '../libocrpc/Transport/TlsClient.vala',
    '../libocrpc/Transport/Cert.vala',
    '../libocrpc/Http/Route.vala',
    '../libocrpc/Transport/SocketListen.vala',
    '../libocrpc/Client/namespace.vala',
    '../libocrpc/Client/PendingWrite.vala',
    '../libocrpc/Client/Session.vala',
    '../libocrpc/Client/SocketSessionBase.vala',
    '../libocrpc/Client/SocketSession.vala',
    '../libocrpc/Client/HttpBin.vala',
    '../libocrpc/Client/HttpJson.vala',
    '../libocrpc/Client/TlsSession.vala',
    '../libocrpc/ClientBoot.vala',
    '../libocrpc/Transport/PairPublish.vala',
    # libochf sources (Hub catalog — depends on libocrpc)
    '../libochf/namespace.vala',
    '../libochf/ModelFile.vala',
    '../libochf/ModelHubTypes.vala',
    '../libochf/Model.vala',
    '../libochf/ModelArray.vala',
    '../libochf/ModelTreeArray.vala',
    '../libochf/Download.vala',
    '../libochf/Param/Search.vala',
    # libocfiles sources (RPC client — must come before liboccoder and liboctools)
    '../libocfiles/namespace.vala',  # Namespace documentation
    '../libocfiles/BufferProviderBase.vala',
    '../libocfiles/FileBuffer.vala',  # Must come before File.vala (File uses FileBuffer)
    '../libocfiles/DummyFileBuffer.vala',
    '../libocfiles/FileChange.vala',  # Must come after FileBuffer (FileBuffer uses FileChange)
    '../libocfiles/FileChangePart.vala',
    '../libocfiles/FileHistory.vala',  # Uses FileBase
    '../libocfiles/FileAlias.vala',
    '../libocfiles/FileWithHistory.vala',
    '../libocfiles/FileDiffPart.vala',  # after FileWithHistory — match libocfiles/meson.build
    '../libocfiles/GitProviderBase.vala',
    '../libocfiles/Copyable.vala',
    '../libocfiles/Diff/Patch.vala',
    '../libocfiles/Diff/PatchApplier.vala',
    '../libocfiles/Diff/Differ.vala',
    '../libocfiles/SQT/VectorMetadata.vala',  # OLLMfiles.SQT namespace
    '../libocfiles/FileBase.vala',
    '../libocfiles/File.vala',
    '../libocfiles/Folder.vala',
    '../libocfiles/FolderFiles.vala',
    '../libocfiles/ProjectFile.vala',
    '../libocfiles/ProjectFiles.vala',
    '../libocfiles/ReviewFiles.vala',  # Uses ProjectFiles
    '../libocfiles/ProjectList.vala',
    '../libocfiles/ProjectManager.vala',
    '../libocfiles/DeleteManager.vala',  # Uses ProjectManager
    # libocmarkdown sources (must come before libocmarkdowngtk)
    '../libocmarkdown/Parser.vala',
    '../libocmarkdown/TableState.vala',
    '../libocmarkdown/MarkerMap.vala',
    '../libocmarkdown/FormatMap.vala',
    '../libocmarkdown/StartMap.vala',
    '../libocmarkdown/LeftMap.vala',
    '../libocmarkdown/RightMap.vala',
    '../libocmarkdown/EndMap.vala',
    '../libocmarkdown/BlockMap.vala',
    '../libocmarkdown/ActionBlock.vala',
    '../libocmarkdown/Change.vala',
    '../libocmarkdown/ListMap.vala',
    '../libocmarkdown/RenderBase.vala',
    '../libocmarkdown/document/Node.vala',
    '../libocmarkdown/document/Format.vala',
    '../libocmarkdown/document/Block.vala',
    '../libocmarkdown/document/ListItem.vala',
    '../libocmarkdown/document/List.vala',
    '../libocmarkdown/document/Document.vala',
    '../libocmarkdown/document/Render.vala',
    '../libocmarkdown/PangoRender.vala',
    '../libocmarkdown/DummyRenderer.vala',
    '../libocmarkdown/HtmlParser.vala',
    '../libocmarkdown/HtmlRender.vala',
    '../libocmarkdown/Tags.vala',
    '../libocmarkdown/TagsTable.vala',
    '../libocmarkdown/Writer.vala',
    # libocmarkdowngtk sources (depends on libocmarkdown)
    '../libocmarkdowngtk/Render.vala',
    '../libocmarkdowngtk/RenderSourceView.vala',
    '../libocmarkdowngtk/RenderToolOutput.vala',
    '../libocmarkdowngtk/State.vala',
    '../libocmarkdowngtk/TopState.vala',
    '../libocmarkdowngtk/Table.vala',
    # libollamaweb sources (parsed directly to avoid requiring built VAPI in docs-only CI job)
    '../libollamaweb/ModelVariant.vala',
    '../libollamaweb/Model.vala',
    '../libollamaweb/Search/Category.vala',
    '../libollamaweb/Search/Parser.vala',
    '../libollamaweb/Search/Client.vala',
    '../libollamaweb/Search/Service.vala',
    '../libollamaweb/Search/Cache.vala',
    '../libollamaweb/Search/Session.vala',
    # libollmchat sources (depends on libocsqlite)
    '../libollmchat/namespace.vala',  # Namespace documentation
    '../libollmchat/ApplicationInterface.vala',
    '../libollmchat/ChatDesktopInterface.vala',
    '../libollmchat/Settings/namespace.vala',  # Settings namespace documentation
    '../libollmchat/Settings/AgentConfig.vala',  # Before Config2 (Config2.agents uses AgentConfig)
    '../libollmchat/Settings/Window.vala',  # Before Config2 (Config2.windows uses Window)
    '../libollmchat/Settings/Filesd.vala',  # Before Config2 (Config2.filesd)
    '../libollmchat/Settings/FilesdClient.vala',  # Before Config2 (Config2.filesd_client)
    '../libollmchat/Settings/Connection.vala',
    '../libollmchat/Settings/ConnectionList.vala',  # Before Config2 (Config2.connections)
    '../libollmchat/Settings/Config2.vala',
    '../libollmchat/Settings/ConnectionModels.vala',
    '../libollmchat/Settings/SearchFault.vala',
    '../libollmchat/Settings/ModelUsage.vala',
    '../libollmchat/Settings/BaseToolConfig.vala',
    '../libollmchat/Settings/RequiresModelsInterface.vala',
    '../libollmchat/Settings/SearchResults.vala',
    '../libollmchat/OllmError.vala',  # Must come early - used by many files
    '../libollmchat/Client.vala',
    '../libollmchat/Call/namespace.vala',  # Call namespace documentation
    '../libollmchat/Call/Base.vala',
    '../libollmchat/Call/ChatBase.vala',
    '../libollmchat/Call/ChatCompletions.vala',
    '../libollmchat/Call/Chat.vala',
    '../libollmchat/Call/ReplayChat.vala',
    '../libollmchat/Call/Embed.vala',
    '../libollmchat/Call/Embeddings.vala',
    '../libollmchat/Call/Completions.vala',
    '../libollmchat/Call/Models.vala',
    '../libollmchat/Call/Options.vala',
    '../libollmchat/Call/Ps.vala',
    '../libollmchat/Call/ShowModel.vala',
    '../libollmchat/Call/Version.vala',
    '../libollmchat/Call/Pull.vala',
    '../libollmchat/Call/Create.vala',
    '../libollmchat/Call/Delete.vala',
    '../libollmchat/Message.vala',
    '../libollmchat/MessageQueue.vala',
    '../libollmchat/ChatContentInterface.vala',
    '../libollmchat/Response/namespace.vala',  # Response namespace documentation
    '../libollmchat/Response/Base.vala',
    '../libollmchat/Response/CallFunction.vala',
    '../libollmchat/Response/Chunk.vala',
    '../libollmchat/Response/Chat.vala',
    '../libollmchat/Response/FloatArray.vala',
    '../libollmchat/Response/Embed.vala',
    '../libollmchat/Response/EmbeddingDatum.vala',
    '../libollmchat/Response/Usage.vala',  # Required before EmbeddingList (references Usage)
    '../libollmchat/Response/EmbeddingList.vala',
    '../libollmchat/Response/Model.vala',
    '../libollmchat/Response/Pull.vala',
    '../libollmchat/Response/Create.vala',
    '../libollmchat/Response/ToolCall.vala',
    '../libollmchat/Tool/namespace.vala',  # Tool namespace documentation
    '../libollmchat/Tool/RequestBase.vala',
    '../libollmchat/Tool/BaseTool.vala',
    '../libollmchat/Tool/WrapInterface.vala',
    '../libollmchat/Tool/UiWidgets.vala',
    '../libollmchat/Tool/ParamParser.vala',
    '../libollmchat/Tool/Param.vala',
    '../libollmchat/Tool/ParamSimple.vala',
    '../libollmchat/Tool/ParamObject.vala',
    '../libollmchat/Tool/ParamArray.vala',
    '../libollmchat/Tool/Function.vala',
    '../libollmchat/ChatPermission/namespace.vala',  # ChatPermission namespace documentation
    '../libollmchat/ChatPermission/Provider.vala',
    '../libollmchat/ChatPermission/Dummy.vala',
    '../libollmchat/Prompt/namespace.vala',  # Prompt namespace documentation
    '../libollmchat/Prompt/Template.vala',  # Must come before libocvector PromptTemplate (extends this)
    '../libollmchat/Agent/namespace.vala',  # Agent namespace documentation
    '../libollmchat/Agent/Factory.vala',  # Must come before History/Manager.vala (Manager uses Agent.Factory)
    '../libollmchat/Agent/Interface.vala',  # Must come before Base (Base implements Interface)
    '../libollmchat/Agent/Base.vala',  # Must come after Factory (Base references Factory)
    '../libollmchat/Agent/Summarizer.vala',  # Must come after Agent/Base and Agent/Factory
    '../libollmchat/Agent/JustAskFactory.vala',  # Must come after Base (JustAskFactory uses Factory)
    '../libollmchat/Agent/JustAsk.vala',  # Must come after JustAskFactory (JustAsk uses Base)
    '../libollmchat/Chatter/namespace.vala',
    '../libollmchat/Chatter/Factory.vala',
    '../libollmchat/Chatter/PendingMessage.vala',
    '../libollmchat/Chatter/Agent.vala',
    '../libollmchat/History/namespace.vala',  # History namespace documentation
    '../libollmchat/History/Manager.vala',
    '../libollmchat/History/SessionList.vala',  # Must come after Manager (Manager uses SessionList)
    '../libollmchat/History/SessionBase.vala',
    '../libollmchat/History/Session.vala',
    '../libollmchat/History/EmptySession.vala',
    '../libollmchat/History/SessionJson.vala',
    '../libollmchat/History/SessionPlaceholder.vala',
    '../libollmchat/History/TitleGenerator.vala',
    '../libollmchat/Call/Generate.vala',
    '../libollmchat/Response/Generate.vala',
    # libocwebkit (browser tool — depends on libollmchat Tool.BaseTool)
    '../libocwebkit/namespace.vala',
    '../libocwebkit/A11y.vala',
    '../libocwebkit/linux/BackupSpi.vala',
    '../libocwebkit/A11yParse.vala',
    '../libocwebkit/Browser.vala',
    '../libocwebkit/BrowserStack.vala',
    '../libocwebkit/Cloudflare.vala',
    '../libocwebkit/Request.vala',
    '../libocwebkit/Tool.vala',
    '../libocwebkit/WebDriverValue.vala',
    '../libocwebkit/linux/WebDriver.vala',
    '../libocwebkit/linux/WebViewAuto.vala',
    # liboctools sources (RPC tool impls — depends on libollmchat and libocfiles)
    '../liboctools/ReadFile/Tool.vala',
    '../liboctools/ReadFile/Request.vala',
    '../liboctools/ReadFile/Read.vala',
    '../liboctools/EditMode/Tool.vala',
    '../liboctools/EditMode/Request.vala',
    '../liboctools/EditMode/Stream.vala',
    '../liboctools/WriteFile/Tool.vala',
    '../liboctools/WriteFile/Request.vala',
    '../liboctools/RunCommand/Tool.vala',
    '../liboctools/FileVerification.vala',
    '../liboctools/RunCommand/Request.vala',
    '../liboctools/Bash/Tool.vala',
    '../liboctools/Bash/Request.vala',
    '../liboctools/WebFetch/Tool.vala',
    '../liboctools/WebFetch/Request.vala',
    '../liboctools/GoogleSearch/Tool.vala',
    '../liboctools/GoogleSearch/Request.vala',
    '../liboctools/GoogleSearch/Config.vala',
    '../liboctools/CodebaseSearch/Config.vala',  # Must come before Tool (Tool uses CodebaseSearchToolConfig)
    '../liboctools/CodebaseSearch/Tool.vala',
    '../liboctools/CodebaseSearch/Request.vala',  # Must come before Registry (Registry uses CodebaseSearch)
    '../liboctools/SessionFetch/Tool.vala',
    '../liboctools/SessionFetch/Request.vala',
    '../liboctools/HuggingFace/Tool.vala',
    '../liboctools/HuggingFace/Request.vala',
    '../liboctools/ToolBuilder.vala',
    '../liboctools/Child/Parser.vala',
    '../liboctools/Child/Tool.vala',
    '../liboctools/Child/Factory.vala',
    '../liboctools/Child/Agent.vala',
    '../liboctools/Child/Request.vala',
    '../liboctools/Child/Config.vala',
    '../liboctools/Registry.vala',
    # libocbwrap sources (must come before libocmcp which uses OLLMbwrap)
    '../libocbwrap/namespace.vala',
    '../libocbwrap/FileVerification.vala',
    '../libocbwrap/NoOpFileVerification.vala',
    '../libocbwrap/Bubble.vala',
    '../libocbwrap/Overlay.vala',
    '../libocbwrap/RunSeccomp.vala',
    '../libocbwrap/Scan.vala',
    # libocmcp sources (depends on libollmchat, libocfiles, libocbwrap)
    '../libocmcp/McpTypes.vala',
    '../libocmcp/Config.vala',
    '../libocmcp/Client/Base.vala',
    '../libocmcp/Client/Stdio.vala',
    '../libocmcp/Client/Http.vala',
    '../libocmcp/Factory.vala',
    '../libocmcp/Tool.vala',
    '../libocmcp/Request.vala',
    '../libocmcp/Loader.vala',
    '../libocmcp/Registry.vala',
    # liboccoder sources (depends on libocsqlite and libocfiles)
    '../liboccoder/namespace.vala',  # Namespace documentation
    '../liboccoder/BufferProvider.vala',
    '../liboccoder/GtkSourceFileBuffer.vala',  # Must come before SourceView.vala (SourceView uses GtkSourceFileBuffer)
    '../liboccoder/ChangeView.vala',
    '../liboccoder/SearchableDropdown.vala',
    '../liboccoder/ProjectDropdown.vala',
    '../liboccoder/FileDropdown.vala',
    '../liboccoder/HoldButton.vala',
    '../liboccoder/Diff/ReviewBar.vala',  # Must come before SourceView (SourceView uses OLLMcoder.Diff)
    '../liboccoder/SourceView.vala',
    '../liboccoder/SelectorPull.vala',
    '../liboccoder/ProjectSelector.vala',
    '../liboccoder/DocView.vala',
    '../liboccoder/MarkdownView.vala',
    '../liboccoder/CoderView.vala',
    '../liboccoder/Folder/TreeStore.vala',
    '../liboccoder/Folder/Tree.vala',
    '../liboccoder/File/ListStore.vala',
    '../liboccoder/File/List.vala',
    '../liboccoder/Folder/Browse.vala',
    '../liboccoder/File/Nav.vala',
    '../liboccoder/File/Overlay.vala',
    '../liboccoder/File/Pullout.vala',
    '../liboccoder/AgentFactory.vala',  # Must come after SourceView (AgentFactory uses SourceView)
    '../liboccoder/Agent.vala',  # Must come after AgentFactory (Agent uses AgentFactory)
    '../liboccoder/AgentPi/namespace.vala',
    '../liboccoder/AgentPi/Factory.vala',
    '../liboccoder/AgentPi/Agent.vala',
    '../liboccoder/AgentPi/PendingMessage.vala',
    '../liboccoder/AgentPi/Skill.vala',
    '../liboccoder/AgentPi/SkillSet.vala',
    '../liboccoder/Skill/PromptTemplate.vala',
    '../liboccoder/Skill/Definition.vala',
    '../liboccoder/Skill/Manager.vala',
    '../liboccoder/Skill/Factory.vala',
    '../liboccoder/Task/PhaseEnum.vala',  # Task: PhaseEnum — before Step/Details
    '../liboccoder/Task/ProgressItem.vala',
    '../liboccoder/Task/ProgressRunner.vala',
    '../liboccoder/Task/Step.vala',     # Task: Task → Details
    '../liboccoder/Task/Details.vala',  # Task: Details → ResultParser, Tool
    '../liboccoder/Task/ValidateLink.vala',  # after Details — match liboccoder/meson.build
    '../liboccoder/Task/ResolveLink.vala',
    '../liboccoder/Task/Tool.vala',     # Task: Tool → Details
    '../liboccoder/Task/ToolList.vala',
    '../liboccoder/Task/WriteChange.vala',  # after Tool — match liboccoder/meson.build
    '../liboccoder/Task/List.vala',     # Task: List → Step, Details
    '../liboccoder/Task/ProgressList.vala',
    '../liboccoder/Task/ProgressView.vala',
    '../liboccoder/Skill/Runner.vala',  # after Task/ProgressList (Runner.progress) — match liboccoder/meson.build
    '../liboccoder/Action/Base.vala',
    '../liboccoder/Action/PostExamMerge.vala',
    '../liboccoder/Action/ExamSequence.vala',
    '../liboccoder/Action/RunTools.vala',
    '../liboccoder/Action/RefOnly.vala',
    '../liboccoder/Action/WriteExec.vala',
    '../liboccoder/Task/ResultParser.vala',  # Task: ResultParser → List, Step, Details, Tool
    '../liboccoder/List/SortedList.vala',  # Must come before Approvals (Approvals uses SortedList)
    '../liboccoder/Approvals.vala',
    # examples base classes
    '../examples/TestAppBase.vala',
    # libollmchatgtk sources (depends on libollmchat, libocmarkdown, libocmarkdowngtk)
    '../libollmchatgtk/ChatWidget.vala',
    '../libollmchatgtk/ChatView.vala',
    '../libocmarkdowngtk/RenderBox.vala',
    '../libollmchatgtk/ChatInput.vala',
    '../libollmchatgtk/MessageQueueView.vala',
    '../libollmchatgtk/ScrolledView.vala',
    '../libollmchatgtk/ModelPopover.vala',
    '../libollmchatgtk/ChatBar.vala',
    '../libollmchatgtk/Sudo.vala',
    '../libollmchatgtk/ChatPermission.vala',
    '../libollmchatgtk/HistoryBrowser.vala',
    '../libollmchatgtk/Tools/Permission.vala',
    '../libollmchatgtk/List/ModelUsageFilter.vala',
    '../libollmchatgtk/List/ModelUsageSort.vala',
    '../libollmchatgtk/List/ModelUsageFactory.vala',
    '../libollmchatgtk/List/SortedList.vala',
    # ollmapp application sources
    # Note: version_fake.vala defines internal OLLMapp.APP_VERSION and OLLMchat.VERSION (not documented)
    'version_fake.vala',
    '../ollmapp/Application.vala',
    '../ollmapp/ClientCert.vala',
    '../ollmapp/About.vala',
    '../ollmapp/ChatUserInterface.vala',  # Must come before Window (Window implements interface)
    '../ollmapp/Agent/Dropdown.vala',  # Must come before Window (Window uses Agent.Dropdown)
    '../ollmapp/Agent/Manager.vala',  # Must come before Window (Window uses Agent.Manager)
    '../ollmapp/Initialize.vala',  # Must come before Window (Window uses Initialize)
    '../ollmapp/Window.vala',
    '../ollmapp/WindowPane.vala',
    '../ollmapp/FileChangeBanner.vala',
    '../ollmapp/ActivityBanner.vala',
    # ollmapp application sources (Settings UI)
    '../ollmapp/SettingsDialog/ConnectionAdd.vala',
    '../ollmapp/SettingsDialog/ConnectionRow.vala',
    '../ollmapp/SettingsDialog/FileConnectionAdd.vala',
    '../ollmapp/SettingsDialog/FileConnectionRow.vala',
    '../ollmapp/SettingsDialog/FileServerRow.vala',
    '../ollmapp/SettingsDialog/ApprovedClientRow.vala',
    '../ollmapp/SettingsDialog/SettingsPage.vala',
    '../ollmapp/BusyDialog.vala',
    '../ollmapp/SettingsDialog/PairingDialog.vala',
    '../ollmapp/SettingsDialog/ConnectionsPage.vala',
    '../ollmapp/SettingsDialog/ModelRow.vala',
    '../ollmapp/SettingsDialog/ModelsPage.vala',
    '../ollmapp/SettingsDialog/ProjectSearchFilter.vala',
    '../ollmapp/SettingsDialog/ProjectsPage.vala',
    '../ollmapp/SettingsDialog/AddModelDialog.vala',
    '../ollmapp/SettingsDialog/PullStatus.vala',
    '../ollmapp/SettingsDialog/PullManager.vala',
    '../ollmapp/SettingsDialog/PullManagerThread.vala',
    '../ollmapp/SettingsDialog/PullManagerBanner.vala',
    '../ollmapp/SettingsDialog/SearchablePulldown.vala',
    '../ollmapp/SettingsDialog/MainDialog.vala',
    '../ollmapp/SettingsDialog/ToolsPage.vala',
    '../ollmapp/SettingsDialog/Rows/SkillRow.vala',
    '../ollmapp/SettingsDialog/SkillsPage.vala',
    '../ollmapp/SettingsDialog/Rows/ToolRow.vala',
    '../ollmapp/SettingsDialog/Rows/Row.vala',
    '../ollmapp/SettingsDialog/Rows/Bool.vala',
    '../ollmapp/SettingsDialog/Rows/String.vala',
    '../ollmapp/SettingsDialog/Rows/Connection.vala',
    '../ollmapp/SettingsDialog/Rows/Model.vala',
    '../ollmapp/SettingsDialog/Rows/ModelUsage.vala',
    '../ollmapp/SettingsDialog/Rows/Options.vala',
    '../ollmapp/SettingsDialog/Rows/FloatRow.vala',
    '../ollmapp/SettingsDialog/Rows/IntRow.vala',
  ),
  output: ['valadoc'],
  depends: [valadoc_clean],
  command: [
    valadoc_runner,
    valadoc_dir,
    '--package-name=ollmchat',
    '--package-version=@0@'.format(meson.project_version()),
    '--vapidir', meson.current_source_dir() / '../vapi',
    '--vapidir', meson.current_source_dir() / '../../vapi',
    '--vapidir', meson.current_source_dir() / '../libocrpc',  # libffi.vapi (OLLMrpc.Ffi)
    '--vapidir', '/usr/share/vala/vapi',
    '--pkg=gee-0.8',
    '--pkg=gio-2.0',
    '--pkg=gio-unix-2.0',  # Required for UnixInputStream in Bubble.vala
  ] + gi_valadoc_args + [
    '--pkg=glib-2.0',
    '--pkg=gobject-2.0',
    '--pkg=json-glib-1.0',
    '--pkg=libsoup-3.0',
    '--pkg=libxml-2.0',
    '--pkg=sqlite3',
    '--pkg=gtk4',
    '--pkg=libsecret-1',
    '--pkg=libadwaita-1',
    '--pkg=gtksourceview-5',
    '--pkg=webkitgtk-6.0',  # libocwebkit
    '--pkg=atspi-2',  # libocwebkit A11y
    '--pkg=posix',
    '--pkg=libffi',  # in-tree libocrpc/libffi.vapi (OLLMrpc.Ffi)
    '--pkg=gnutls',  # Transport/Cert.vala (libocrpc product-CA leaf mint)
    '--pkg=fiass',  # FAISS via vapi (used by libocvector)
    '--pkg=tree-sitter',  # Tree-sitter via vapi (used by libocvector)
    '--pkg=seccomp',  # RunSeccomp / Bubble (liboctools)
    '--pkg=linux',  # RunSeccomp: Linux.O_PATH (not in Posix)
    '--pkg=avahi-gobject',  # Transport/PairPublish.vala
    '-D', 'LINUX',  # libocwebkit #if LINUX (WebKit using / WebView)
    # Don't use --pkg for internal libraries (ocmarkdown, ocmarkdowngtk, ocsqlite, occoder, ocvector, octools)
    # - valadoc processes source files directly, so it doesn't need VAPI files.
    # Using --pkg would cause duplicate definition errors since the VAPI contains the same definitions.
    '--doclet=html',
    '--wiki=@0@'.format(meson.current_source_dir() / 'valadoc-wiki'),
    '--directory=' + valadoc_dir,
    '@INPUT@'
  ],
  # Docs are optional; default `ninja` should only rebuild the app/libs.
  build_by_default: false,
  install: false
)

