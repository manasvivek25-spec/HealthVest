import 'package:flutter/material.dart';
import 'package:health_vest_app/services/logging_service.dart';
import 'package:intl/intl.dart';

class ActivityLogsScreen extends StatefulWidget {
  const ActivityLogsScreen({
    super.key,
    required this.userId,
  });

  final String userId;

  @override
  State<ActivityLogsScreen> createState() => _ActivityLogsScreenState();
}

class _ActivityLogsScreenState extends State<ActivityLogsScreen>
    with SingleTickerProviderStateMixin {
  final _loggingService = LoggingService();

  late final TabController _tabController;
  late final Stream<List<AppLog>> _activityStream;
  late final Stream<ActivitySummary> _summaryStream;

  String _selectedFilter = 'all';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _activityStream = _loggingService
        .getUserActivityLogsStream(widget.userId, 100)
        .asBroadcastStream();
    _summaryStream = _loggingService
        .getActivitySummaryStream(widget.userId)
        .asBroadcastStream();
  }

  void _safeSetState(VoidCallback callback) {
    if (!mounted) {
      return;
    }
    setState(callback);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Activity Logs'),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: const [
            Tab(text: 'All Activity'),
            Tab(text: 'Logins'),
            Tab(text: 'Summary'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildActivityTab(),
          _buildLoginsTab(),
          _buildSummaryTab(),
        ],
      ),
    );
  }

  Widget _buildActivityTab() {
    return StreamBuilder<List<AppLog>>(
      stream: _activityStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return _buildLoadingState('Loading activity...');
        }

        if (snapshot.hasError) {
          return _buildErrorState(
            title: 'Unable to load activity',
            message: 'Check your connection or Firestore rules and try again.',
          );
        }

        final activities = snapshot.data ?? const <AppLog>[];
        final filtered = _selectedFilter == 'all'
            ? activities
            : activities.where((log) => log.type == _selectedFilter).toList();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildFilterChip('all', 'All'),
                    const SizedBox(width: 8),
                    _buildFilterChip('login', 'Login'),
                    const SizedBox(width: 8),
                    _buildFilterChip('logout', 'Logout'),
                    const SizedBox(width: 8),
                    _buildFilterChip('data_sync', 'Sync'),
                    const SizedBox(width: 8),
                    _buildFilterChip('error', 'Errors'),
                  ],
                ),
              ),
            ),
            Expanded(
              child: filtered.isEmpty
                  ? _buildEmptyState(
                      icon: Icons.history,
                      title: 'No activity yet',
                      message: _selectedFilter == 'all'
                          ? 'Activity will appear here as the app is used.'
                          : 'No ${_selectedFilter.replaceAll('_', ' ')} events found.',
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.only(bottom: 16),
                      itemCount: filtered.length,
                      itemBuilder: (context, index) {
                        final log = filtered[index];
                        return _buildActivityCard(log);
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildLoginsTab() {
    return StreamBuilder<List<AppLog>>(
      stream: _activityStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return _buildLoadingState('Loading login history...');
        }

        if (snapshot.hasError) {
          return _buildErrorState(
            title: 'Unable to load login history',
            message: 'The app could not read login activity right now.',
          );
        }

        final logins = (snapshot.data ?? const <AppLog>[])
            .where((log) => log.type == 'login')
            .toList();

        if (logins.isEmpty) {
          return _buildEmptyState(
            icon: Icons.login,
            title: 'No login records',
            message: 'Your next successful sign-in will appear here.',
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.only(bottom: 16),
          itemCount: logins.length,
          itemBuilder: (context, index) {
            final log = logins[index];
            final timeStr = DateFormat('MMM d, yyyy h:mm a').format(log.timestamp);
            final email = log.metadata?['email']?.toString() ?? 'Unknown';

            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Container(
                decoration: BoxDecoration(
                  border: const Border(
                    left: BorderSide(
                      color: Color(0xFF4CAF50),
                      width: 4,
                    ),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: ListTile(
                  leading: const Icon(Icons.login, color: Color(0xFF4CAF50)),
                  title: const Text(
                    'Login',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 4),
                      Text(
                        timeStr,
                        style: TextStyle(color: Colors.grey[600], fontSize: 12),
                      ),
                      Text(
                        'Email: $email',
                        style: TextStyle(color: Colors.grey[700], fontSize: 11),
                      ),
                    ],
                  ),
                  isThreeLine: true,
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSummaryTab() {
    return StreamBuilder<ActivitySummary>(
      stream: _summaryStream,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting &&
            !snapshot.hasData) {
          return _buildLoadingState('Building summary...');
        }

        if (snapshot.hasError) {
          return _buildErrorState(
            title: 'Unable to load summary',
            message: 'Activity stats are unavailable right now.',
          );
        }

        final summary = snapshot.data ?? const ActivitySummary.empty();
        if (!summary.hasActivity) {
          return _buildEmptyState(
            icon: Icons.info_outline,
            title: 'No activity data yet',
            message: 'Use the app a bit more and your summary will populate automatically.',
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Activity Statistics',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 16),
              _buildStatRow(
                icon: Icons.login,
                label: 'Total Logins',
                value: '${summary.totalLogins}',
                color: const Color(0xFF4CAF50),
              ),
              const SizedBox(height: 12),
              _buildStatRow(
                icon: Icons.logout,
                label: 'Total Logouts',
                value: '${summary.totalLogouts}',
                color: const Color(0xFFFF9800),
              ),
              const SizedBox(height: 12),
              _buildStatRow(
                icon: Icons.cloud_upload,
                label: 'Data Syncs',
                value: '${summary.totalSyncs}',
                color: const Color(0xFF1E88E5),
              ),
              const SizedBox(height: 12),
              _buildStatRow(
                icon: Icons.error_outline,
                label: 'Errors',
                value: '${summary.totalErrors}',
                color: const Color(0xFFF44336),
              ),
              const SizedBox(height: 24),
              const Text(
                'Recent Activity',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: const Color(0xFF1E88E5).withValues(alpha: 0.2),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildRecentActivityRow(
                      icon: Icons.login,
                      iconColor: const Color(0xFF4CAF50),
                      title: 'Last Login',
                      subtitle: _formatDateTime(
                        summary.lastLogin,
                        emptyLabel: 'No login recorded yet',
                      ),
                    ),
                    if (summary.usedProfileFallback) ...[
                      const SizedBox(height: 8),
                      Text(
                        'Last login is being read from the profile until activity logs catch up.',
                        style: TextStyle(
                          color: Colors.grey[600],
                          fontSize: 11,
                        ),
                      ),
                    ],
                    const SizedBox(height: 20),
                    _buildRecentActivityRow(
                      icon: Icons.cloud_upload,
                      iconColor: const Color(0xFF1E88E5),
                      title: 'Last Data Sync',
                      subtitle: _formatDateTime(
                        summary.lastSync,
                        emptyLabel: 'No syncs yet',
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFilterChip(String value, String label) {
    return FilterChip(
      label: Text(label),
      selected: _selectedFilter == value,
      onSelected: (selected) {
        _safeSetState(() {
          _selectedFilter = selected ? value : 'all';
        });
      },
      backgroundColor: Colors.white,
      selectedColor: const Color(0xFF1E88E5).withValues(alpha: 0.2),
      side: BorderSide(
        color: _selectedFilter == value
            ? const Color(0xFF1E88E5)
            : Colors.grey[300]!,
      ),
    );
  }

  Widget _buildActivityCard(AppLog log) {
    final icon = _getIconForType(log.type);
    final color = _getColorForType(log.type);
    final timeStr = DateFormat('MMM d, yyyy h:mm a').format(log.timestamp);
    final metadataText = _formatMetadata(log.metadata ?? const <String, dynamic>{});
    final hasMetadata = metadataText.isNotEmpty;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: color, width: 4)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: ListTile(
          leading: Icon(icon, color: color, size: 28),
          title: Text(
            log.message,
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 4),
              Text(
                timeStr,
                style: TextStyle(color: Colors.grey[600], fontSize: 12),
              ),
              if (hasMetadata)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    metadataText,
                    style: TextStyle(
                      color: Colors.grey[700],
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ),
            ],
          ),
          isThreeLine: hasMetadata,
        ),
      ),
    );
  }

  Widget _buildStatRow({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 24),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecentActivityRow({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
  }) {
    return Row(
      children: [
        Icon(icon, color: iconColor, size: 24),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 14,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  color: Colors.grey[600],
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLoadingState(String label) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(label),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required IconData icon,
    required String title,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: Colors.grey[300]),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: TextStyle(color: Colors.grey[600]),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorState({
    required String title,
    required String message,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 64, color: Colors.red[300]),
            const SizedBox(height: 16),
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              style: TextStyle(color: Colors.grey[600]),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  IconData _getIconForType(String type) {
    switch (type) {
      case 'login':
        return Icons.login;
      case 'logout':
        return Icons.logout;
      case 'data_sync':
        return Icons.cloud_upload;
      case 'error':
        return Icons.error_outline;
      case 'signup':
        return Icons.person_add;
      default:
        return Icons.info_outline;
    }
  }

  Color _getColorForType(String type) {
    switch (type) {
      case 'login':
        return const Color(0xFF4CAF50);
      case 'logout':
        return const Color(0xFFFF9800);
      case 'data_sync':
        return const Color(0xFF1E88E5);
      case 'error':
        return const Color(0xFFF44336);
      case 'signup':
        return const Color(0xFF2196F3);
      default:
        return Colors.grey;
    }
  }

  String _formatDateTime(DateTime? value, {required String emptyLabel}) {
    if (value == null) {
      return emptyLabel;
    }
    return DateFormat('MMM d, yyyy h:mm a').format(value);
  }

  String _formatMetadata(Map<String, dynamic> metadata) {
    final parts = <String>[];
    metadata.forEach((key, value) {
      if (key != 'timestamp' && value != null && value.toString().isNotEmpty) {
        parts.add('$key: $value');
      }
    });
    return parts.join(' | ');
  }
}
